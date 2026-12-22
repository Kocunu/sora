// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Draw directly at each native icon size to preserve the sharp folded edges.
let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: Int) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat(hex >> 16) / 255, CGFloat((hex >> 8) & 255) / 255,
                                           CGFloat(hex & 255) / 255, 1])!
}
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = size * scale
        let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: CGFloat(n) / 1024, y: CGFloat(n) / 1024)
        let rect = CGRect(x: 87, y: 87, width: 850, height: 850)
        let base = CGPath(roundedRect: rect, cornerWidth: 196, cornerHeight: 196, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 20, color: color(0x040a14).copy(alpha: 0.28))
        ctx.addPath(base)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(base)
        ctx.clip()
        let bg = CGGradient(colorsSpace: space, colors: [color(0x233d59), color(0x0c1421)] as CFArray, locations: nil)!
        ctx.drawLinearGradient(bg, start: CGPoint(x: 340, y: 945), end: CGPoint(x: 645, y: 78), options: [])
        func fold(_ hex: Int, _ points: [(Int, Int)]) {
            ctx.beginPath()
            for (i,p) in points.enumerated() {
                let v = CGPoint(x: p.0, y: p.1)
                if i == 0 { ctx.move(to: v) } else { ctx.addLine(to: v) }
            }
            ctx.closePath()
            ctx.setFillColor(color(hex))
            ctx.fillPath()
        }
        // Two ribbons form an S and a pair of opposed wings.
        fold(0x357fc1, [(224,553),(648,553),(796,385),(385,385)])
        fold(0x75cdff, [(224,553),(385,736),(806,736),(648,553)])
        fold(0xe4f6ff, [(224,553),(385,736),(806,736)])
        fold(0x57b9ff, [(218,288),(376,465),(800,465),(640,288)])
        fold(0xa6e3ff, [(218,288),(376,465),(800,465)])
        let file = folder.appendingPathComponent("icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png")
        let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, ctx.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(destination))
    }
}
