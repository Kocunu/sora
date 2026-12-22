// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include "video_core/sora_graphics.h"
#include "video_core/host_shaders/sora_aa_metal.h"
#include "video_core/host_shaders/sora_post_metal.h"

namespace Metal {
// Keep presentation on the scheduler's command stream. No readback or CPU fence.
// Two ping-pong surfaces per window also cover screenshots without resize churn.
class SoraPost {
    using Vec = std::array<float, 4>;
    struct Screen { Vec rect, color, detail; };
    struct Params { Screen top, bottom; Vec extra, size; };
    static_assert(sizeof(Params) == 128);
    struct Slot { id<MTLTexture> tex[2]{}; };
    Slot slots[3]{};
    id<MTLRenderPipelineState> pipeline = nil;
    bool attempted{};
    std::array<Params,3> passes{};
    unsigned count{};

    bool Ready(const Device& device) {
        if (attempted) return pipeline != nil;
        attempted = true;
        std::string source = "#include <metal_stdlib>\nusing namespace metal;\n";
        source.append(HostShaders::SORA_AA_METAL).append("\n").append(HostShaders::SORA_POST_METAL);
        auto lib = device.CompileShaderLibrary(source, "sora_post");
        if (!lib) return false;
        auto desc = [[MTLRenderPipelineDescriptor alloc] init];
        desc.vertexFunction = [lib newFunctionWithName:@"sora_vertex"];
        desc.fragmentFunction = [lib newFunctionWithName:@"sora_post"];
        desc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
        NSError* error = nil;
        pipeline = [device.GetDevice() newRenderPipelineStateWithDescriptor:desc error:&error];
        if (!pipeline) LOG_ERROR(Render_Metal, "SORA post pipeline: {}", error.localizedDescription.UTF8String);
        return pipeline != nil;
    }
public:
    void Release(const Device& device) {
        for (auto& slot : slots)
            for (auto& tex : slot.tex) {
                if (tex) device.RemoveResidencyAllocation(tex, 0);
                tex = nil;
            }
    }
    id<MTLTexture> Begin(const Device& device, Scheduler& scheduler, const Layout::FramebufferLayout& layout,
                         id<MTLTexture> target, u32 tag) {
        count = 0;
        auto cfg = SoraGraphics::Snapshot();
        if (tag >= 3 || target.pixelFormat != MTLPixelFormatBGRA8Unorm ||
            (cfg.bypass_fast && SoraPresent::CanOmitPresentation())) return target;
        auto rect = [](const Common::Rectangle<u32>& r, bool enabled) -> Vec {
            return enabled ? Vec{float(r.left),float(r.top),float(r.right),float(r.bottom)} : Vec{};
        };
        auto screen = [](const SoraGraphics::Screen& s, Vec r, unsigned stage) -> Screen {
            float op = 0;
            if (stage == 2) op = s.ColorEnabled() ? 3 : 0;
            else if ((stage == 0) == s.sharpen_first) op = s.cas && s.sharpness > 0 ? (s.luma ? 4 : 2) : 0;
            else op = s.fxaa ? 1 : 0;
            return {r, {s.brightness,s.contrast,s.gamma,s.saturation},{s.warmth,s.vibrance,s.sharpness,op}};
        };
        for (unsigned i=0; i<3; ++i) {
            auto a = screen(cfg.top, rect(layout.top_screen,layout.top_screen_enabled), i);
            auto b = screen(cfg.bottom, rect(layout.bottom_screen,layout.bottom_screen_enabled), i);
            if (!a.detail[3] && !b.detail[3]) continue;
            passes[count++] = {a,b,rect(layout.additional_screen,layout.additional_screen_enabled),
                {1.f/target.width,1.f/target.height,cfg.split,float(layout.additional_screen_is_bottom)}};
        }
        if (!count || !Ready(device)) return target;
        auto& slot = slots[tag];
        for (unsigned i=0; i<std::min(count,2u); ++i) {
            auto& tex = slot.tex[i];
            if (tex && tex.width == target.width && tex.height == target.height) continue;
            if (tex) device.RemoveResidencyAllocation(tex, scheduler.CurrentTick());
            auto desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:target.pixelFormat
                 width:target.width height:target.height mipmapped:NO];
            desc.storageMode = MTLStorageModePrivate;
            desc.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
            tex = [device.GetDevice() newTextureWithDescriptor:desc];
            if (!tex) return target;
            tex.label = @"SORA post";
            device.AddResidencyAllocation(tex);
        }
        return slot.tex[0];
    }
    void Finish(Scheduler& scheduler, id<MTLTexture> target, id<MTLSamplerState> sampler, u32 tag) {
        for (unsigned i=0; i<count; ++i) {
            auto src = slots[tag].tex[i%2];
            auto dst = i+1 == count ? target : slots[tag].tex[(i+1)%2];
            auto pass = [MTLRenderPassDescriptor renderPassDescriptor];
            pass.colorAttachments[0].texture = dst;
            pass.colorAttachments[0].loadAction = MTLLoadActionDontCare;
            pass.colorAttachments[0].storeAction = MTLStoreActionStore;
            RenderPassKey key{.color = {.texture = (__bridge const void*)dst}};
            if (@available(macOS 26.0,*)) {
                if (scheduler.SupportsMetal4()) {
                    auto enc = scheduler.BeginMetal4RenderPass(key, pass, false);
                    auto ft = scheduler.GetMetal4FragArgTable();
                    [ft setAddress:scheduler.WriteMetal4InlineBytes(&passes[i],sizeof(Params)) atIndex:0];
                    [ft setTexture:src.gpuResourceID atIndex:0];
                    [ft setSamplerState:sampler.gpuResourceID atIndex:0];
                    [enc setRenderPipelineState:pipeline];
                    [enc setArgumentTable:ft atStages:MTLRenderStageFragment];
                    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
                    scheduler.EndEncoding();
                    continue;
                }
            }
            auto enc = scheduler.BeginRenderPass(key, pass, false);
            [enc setRenderPipelineState:pipeline];
            [enc setFragmentBytes:&passes[i] length:sizeof(Params) atIndex:0];
            [enc setFragmentTexture:src atIndex:0];
            [enc setFragmentSamplerState:sampler atIndex:0];
            [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            scheduler.EndEncoding();
        }
    }
};
}
