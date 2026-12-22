// Copyright 2026 Citra Emulator Project / Azahar Emulator Project
// Licensed under GPLv2 or any later version
// Refer to the misc/licenses/gplv2.txt file included.

#include <algorithm>
#include <cmath>
#include "azahar_fuji_mac/FujiEmuWindow.h"
#include "azahar_fuji_mac/FujiGameController.h"
#include "core/core.h"
#include "video_core/gpu.h"
#include "video_core/renderer_base.h"

FujiEmuWindow::FujiEmuWindow() = default;

FujiEmuWindow::~FujiEmuWindow() {
    window_info.render_surface = nullptr;
    attached_layer = nil;
}

void FujiEmuWindow::PollEvents() {}

Frontend::EmuWindow::CursorInfo FujiEmuWindow::GetCursorInfo() const {
    const auto& layout = GetFramebufferLayout();
    const auto& screen = layout.bottom_screen;
    const bool visible = layout.bottom_screen_enabled && screen.GetWidth() && screen.GetHeight();
    float x = 0, y = 0;
    if (!FujiGameController::GetStylusPosition(visible, layout.is_rotated, x, y)) {
        return {};
    }
    return {true, x * screen.GetWidth(), y * screen.GetHeight()};
}

std::unique_ptr<Frontend::GraphicsContext> FujiEmuWindow::CreateSharedContext() const {
    return std::make_unique<Frontend::GraphicsContext>();
}

void FujiEmuWindow::AttachSurface(CAMetalLayer* metal_layer, u32 pixel_width, u32 pixel_height,
                                  float backing_scale, Core::System* system) {
    attached_layer = metal_layer;
    current_scale = std::max(backing_scale, 1.0f);
    last_pixel_width = std::max(pixel_width, 1u);
    last_pixel_height = std::max(pixel_height, 1u);

    window_info.type = Frontend::WindowSystemType::MacOS;
    window_info.display_connection = nullptr;
    window_info.render_surface = metal_layer ? (__bridge void*)metal_layer : nullptr;
    window_info.render_surface_scale = current_scale;

    UpdateCurrentFramebufferLayout(last_pixel_width, last_pixel_height);

    if (system && system->IsPoweredOn()) {
        system->GPU().Renderer().NotifySurfaceChanged(false);
    }
}

void FujiEmuWindow::UpdateDrawableSize(u32 pixel_width, u32 pixel_height, float backing_scale,
                                       Core::System* system) {
    const float clamped_scale = std::max(backing_scale, 1.0f);
    const bool scale_changed = std::abs(clamped_scale - current_scale) > 0.001f;
    current_scale = clamped_scale;
    last_pixel_width = std::max(pixel_width, 1u);
    last_pixel_height = std::max(pixel_height, 1u);
    window_info.render_surface_scale = current_scale;

    UpdateCurrentFramebufferLayout(last_pixel_width, last_pixel_height);

    if (scale_changed && system && system->IsPoweredOn()) {
        system->GPU().Renderer().NotifySurfaceChanged(false);
    }
}

void FujiEmuWindow::RefreshLayout() {
    UpdateCurrentFramebufferLayout(last_pixel_width, last_pixel_height);
}

void FujiEmuWindow::DetachSurface(Core::System* system) {
    window_info.render_surface = nullptr;
    attached_layer = nil;
    if (system && system->IsPoweredOn()) {
        system->GPU().Renderer().NotifySurfaceChanged(false);
    }
}
