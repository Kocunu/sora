// SPDX-License-Identifier: GPL-3.0-or-later
import MetalKit
import SwiftUI

/// A local test chart for the display shaders. Never reads the game's frame or user files.
struct SoraShaderPreview: NSViewRepresentable {
    let values: [String:Double]
    let prefix: String
    let split: Double
    func makeNSView(context: Context) -> PreviewSurface {
        PreviewSurface(frame:.zero,device:MTLCreateSystemDefaultDevice())
    }
    func updateNSView(_ view:PreviewSurface,context:Context) {
        view.configure(values,prefix:prefix,split:Float(split))
    }
}

@MainActor final class PreviewSurface: MTKView {
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var sampler: MTLSamplerState?
    private var chart: MTLTexture?
    private var pool: [MTLTexture] = []
    private var parameters: [[Float]] = []
    private var initialized = false

    private func prepare() throws {
        guard let device else { return }
        isPaused = true
        enableSetNeedsDisplay = true
        autoResizeDrawable = false
        colorPixelFormat = .bgra8Unorm
        drawableSize = CGSize(width:800,height:240)
        queue = device.makeCommandQueue()
        let desc = MTLSamplerDescriptor()
        desc.magFilter = .linear
        desc.minFilter = .linear
        desc.sAddressMode = .clampToEdge
        desc.tAddressMode = .clampToEdge
        sampler = device.makeSamplerState(descriptor:desc)
        guard let url = Bundle.main.url(forResource:"SoraPreview",withExtension:"txt") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let lib = try device.makeLibrary(source:String(contentsOf:url,encoding:.utf8),options:nil)
        let ps = MTLRenderPipelineDescriptor()
        ps.vertexFunction = lib.makeFunction(name:"sora_vertex")
        ps.fragmentFunction = lib.makeFunction(name:"sora_post")
        ps.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline = try device.makeRenderPipelineState(descriptor:ps)
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:800,height:240,mipmapped:false)
        td.storageMode = .shared
        td.usage = .shaderRead
        chart = device.makeTexture(descriptor:td)
        td.storageMode = .private
        td.usage = [.renderTarget,.shaderRead]
        pool = (0..<2).compactMap { _ in device.makeTexture(descriptor:td) }
        guard let bmp = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:800,pixelsHigh:240,
              bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,
              bitmapFormat:[.alphaFirst,.thirtyTwoBitLittleEndian],bytesPerRow:3200,bitsPerPixel:32),
              let context = NSGraphicsContext(bitmapImageRep:bmp), let pixels = bmp.bitmapData else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let box = NSRect(x:0,y:0,width:800,height:240)
        NSGradient(colors:[NSColor(srgbRed:1,green:0.66,blue:0.37,alpha:1),
                           NSColor(srgbRed:0.61,green:0.48,blue:0.75,alpha:1),
                           NSColor(srgbRed:0.10,green:0.23,blue:0.48,alpha:1)])?.draw(in:box,angle:90)
        NSColor(srgbRed:1,green:0.91,blue:0.71,alpha:1).setFill()
        NSBezierPath(ovalIn:NSRect(x:495,y:65,width:110,height:110)).fill()
        for layer in 0...2 {
            let path = NSBezierPath()
            path.move(to:.zero)
            for x in stride(from:0,through:800,by:2) {
                let t = Double(x + layer*124)
                let y = 110 - Double(35*layer) + sin(t*0.012)*31 + cos(t*0.033)*13 + sin(t*0.18)*2
                path.line(to:NSPoint(x:Double(x),y:y))
            }
            path.line(to:NSPoint(x:800,y:0))
            path.close()
            let v = Double(layer)
            NSColor(srgbRed:0.29-v*0.114,green:0.28-v*0.083,blue:0.51-v*0.134,alpha:1).setFill()
            path.fill()
        }
        ("SORA" as NSString).draw(at:NSPoint(x:38,y:116),withAttributes:[
            .font:NSFont.systemFont(ofSize:56,weight:.semibold),.foregroundColor:NSColor.white])
        ("0123   45   6789" as NSString).draw(at:NSPoint(x:40,y:80),withAttributes:[
            .font:NSFont.monospacedDigitSystemFont(ofSize:25,weight:.medium),.foregroundColor:NSColor.white])
        NSGraphicsContext.restoreGraphicsState()
        chart?.replace(region:MTLRegionMake2D(0,0,800,240),mipmapLevel:0,withBytes:pixels,bytesPerRow:3200)
    }

    func configure(_ data:[String:Double],prefix:String,split:Float) {
        if !initialized {
            initialized = true
            do { try prepare() } catch {
                NSLog("SORA preview unavailable: %@",error.localizedDescription)
                let label = NSTextField(labelWithString:"Metal · —")
                addSubview(label)
                return
            }
        }
        func value(_ key:String,_ fallback:Double=0) -> Float { Float(data[prefix+key] ?? fallback) }
        var stages:[Float] = []
        if value("fxaa") > 0.5 { stages.append(1) }
        if value("cas") > 0.5 && value("sharpness") > 0 { stages.append(value("luma") > 0.5 ? 4 : 2) }
        if value("first") > 0.5 { stages.reverse() }
        stages.append(3)
        parameters = stages.map { op in
            var p:[Float] = [0,0,800,240,value("brightness"),value("contrast",1),value("gamma",1),
                             value("saturation",1),value("warmth"),value("vibrance"),value("sharpness"),op]
            p += Array(repeating:0,count:16)
            p += [1/800,1/240,split,0]
            return p
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect:NSRect) {
        guard pool.count == 2, let pipeline, let sampler, let chart, let drawable=currentDrawable,
              let command = queue?.makeCommandBuffer(), !parameters.isEmpty else { return }
        var input = chart
        for (i,p) in parameters.enumerated() {
            let output = i+1 == parameters.count ? drawable.texture : pool[i]
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = output
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            guard let enc = command.makeRenderCommandEncoder(descriptor:pass) else { return }
            enc.setRenderPipelineState(pipeline)
            enc.setFragmentTexture(input,index:0)
            enc.setFragmentSamplerState(sampler,index:0)
            p.withUnsafeBytes { enc.setFragmentBytes($0.baseAddress!,length:$0.count,index:0) }
            enc.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
            enc.endEncoding()
            input = output
        }
        command.present(drawable)
        command.commit()
    }
}
