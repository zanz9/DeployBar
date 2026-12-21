import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func gradient(_ from: CGColor, _ to: CGColor) -> CGGradient {
    CGGradient(colorsSpace: colorSpace, colors: [from, to] as CFArray, locations: [0, 1])!
}

func makeIcon(size: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                        bytesPerRow: 0, space: colorSpace,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(size) / 1024
    ctx.scaleBy(x: scale, y: scale)
    let tile = CGPath(roundedRect: CGRect(x: 104, y: 104, width: 816, height: 816),
                      cornerWidth: 192, cornerHeight: 192, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -16), blur: 30, color: color(0.08, 0.04, 0.19, 0.35))
    ctx.setFillColor(color(0.20, 0.11, 0.43))
    ctx.addPath(tile)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(tile)
    ctx.clip()
    ctx.drawLinearGradient(gradient(color(0.37, 0.23, 0.69), color(0.12, 0.08, 0.25)),
                           start: CGPoint(x: 190, y: 913), end: CGPoint(x: 856, y: 111), options: [])
    ctx.restoreGState()

    ctx.setLineWidth(4)
    ctx.setStrokeColor(color(0.92, 0.88, 1.0, 0.27))
    ctx.addPath(tile)
    ctx.strokePath()

    // The ring is a deploy indicator; the gap and tip stay distinct at 16 px.
    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setLineWidth(59)
    ctx.addArc(center: CGPoint(x: 512, y: 512), radius: 242,
               startAngle: .pi * 0.18, endAngle: .pi * 1.89, clockwise: false)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    ctx.drawLinearGradient(gradient(color(0.83, 0.71, 1.0), color(0.45, 0.76, 1.0)),
                           start: CGPoint(x: 299, y: 744), end: CGPoint(x: 733, y: 267), options: [])
    ctx.restoreGState()

    // Up arrow centered in the status ring.
    ctx.setStrokeColor(color(0.99, 0.97, 1.0))
    ctx.setLineWidth(66)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.move(to: CGPoint(x: 512, y: 396))
    ctx.addLine(to: CGPoint(x: 512, y: 632))
    ctx.strokePath()
    ctx.move(to: CGPoint(x: 407, y: 525))
    ctx.addLine(to: CGPoint(x: 512, y: 632))
    ctx.addLine(to: CGPoint(x: 617, y: 525))
    ctx.strokePath()

    return ctx.makeImage()!
}

for size in [16, 32, 128, 256, 512] {
    for density in [1, 2] {
        let suffix = density == 2 ? "@2x" : ""
        let file = output.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, makeIcon(size: size * density), nil)
        precondition(CGImageDestinationFinalize(destination))
    }
}
