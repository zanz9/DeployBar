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

    // Match the shipping-box motif in the menu using original vector geometry.
    func path(_ points: [CGPoint], closed: Bool = false) -> CGPath {
        let shape = CGMutablePath()
        shape.move(to: points[0])
        points.dropFirst().forEach { shape.addLine(to: $0) }
        if closed { shape.closeSubpath() }
        return shape
    }
    let top = CGPoint(x: 512, y: 761)
    let right = CGPoint(x: 744, y: 639)
    let lowerRight = CGPoint(x: 744, y: 382)
    let bottom = CGPoint(x: 512, y: 259)
    let lowerLeft = CGPoint(x: 280, y: 382)
    let left = CGPoint(x: 280, y: 639)
    let join = CGPoint(x: 512, y: 520)
    let outer = path([top, right, lowerRight, bottom, lowerLeft, left], closed: true)

    ctx.setFillColor(color(0.73, 0.66, 1.0, 0.24))
    ctx.addPath(path([top, right, join, left], closed: true))
    ctx.fillPath()
    ctx.setFillColor(color(0.32, 0.57, 1.0, 0.16))
    ctx.addPath(path([join, right, lowerRight, bottom], closed: true))
    ctx.fillPath()

    ctx.setLineJoin(.round)
    ctx.setLineCap(.round)
    ctx.setStrokeColor(color(0.99, 0.96, 1.0))
    ctx.setLineWidth(43)
    ctx.addPath(outer)
    ctx.addPath(path([left, join, right]))
    ctx.addPath(path([join, bottom]))
    ctx.strokePath()

    ctx.setStrokeColor(color(0.78, 0.78, 1.0))
    ctx.setLineWidth(36)
    ctx.addPath(path([CGPoint(x: 397, y: 700), CGPoint(x: 630, y: 580)]))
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
