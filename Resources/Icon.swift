import AppKit
import SwiftUI

// Run with the .iconset directory as the first argument. Coordinates below
// are on the macOS 1024-point icon grid, with y increasing upwards.
let directory = URL(fileURLWithPath: CommandLine.arguments[1])
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    let channels = [16, 8, 0].map { CGFloat((hex >> $0) & 255) / 255 }
    return CGColor(colorSpace: rgb, components: channels + [alpha])!
}

func drawIcon(side: Int) -> CGImage {
    let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                            bytesPerRow: 0, space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(side) / 1024
    context.scaleBy(x: scale, y: scale)
    func panel(_ inset: CGFloat = 0) -> CGPath {
        let rect = CGRect(x: 100, y: 100, width: 824, height: 824).insetBy(dx: inset, dy: inset)
        return RoundedRectangle(cornerRadius: 186 - inset, style: .continuous).path(in: rect).cgPath
    }
    func gradient(_ colors: [CGColor]) -> CGGradient {
        CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: nil)!
    }
    func fill(_ path: CGPath, _ colors: [CGColor]) {
        context.saveGState()
        context.addPath(path)
        context.clip()
        let bounds = path.boundingBoxOfPath
        context.drawLinearGradient(gradient(colors),
            start: CGPoint(x: bounds.midX, y: bounds.maxY),
            end: CGPoint(x: bounds.midX, y: bounds.minY), options: [])
        context.restoreGState()
    }
    func shadow(_ path: CGPath, drop: CGFloat, blur: CGFloat, opacity: CGFloat) {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -drop * scale),
                          blur: blur * scale, color: color(0, opacity))
        context.addPath(path)
        context.setFillColor(color(0x101014))
        context.fillPath()
        context.restoreGState()
    }

    shadow(panel(), drop: 18, blur: 30, opacity: 0.36)
    fill(panel(), [color(0x696871), color(0x34333c), color(0x060609)])
    fill(panel(4), [color(0x2c2b31), color(0x18181d), color(0x0c0c10)])

    // Two soft pools of reflected light echo the keyboard preview.
    context.saveGState()
    context.addPath(panel(5))
    context.clip()
    for (x, tint) in [(315, 0xff9245), (737, 0x9980ff)] {
        let center = CGPoint(x: x, y: 504)
        context.drawRadialGradient(gradient([color(tint, 0.17), color(tint, 0.08), color(tint, 0)]),
            startCenter: center, startRadius: 0, endCenter: center, endRadius: 390, options: [])
    }
    context.restoreGState()

    // Match Mark in Window.swift, including its lowered first capsule.
    let compact = side <= 64
    let unit: CGFloat = compact ? 128 / 5.8 : 21
    let width: CGFloat = compact ? 64 : 3.6 * unit
    for (i, height) in [10, 19, 26, 21, 13].enumerated() {
        let h = CGFloat(height) * unit
        let x: CGFloat = (side == 16 ? 480 : 512) + CGFloat(i - 2) * 5.8 * unit
        let y: CGFloat = 512 - (i == 0 ? 4 * unit : 0)
        let rect = CGRect(x: x - width / 2, y: y - h / 2, width: width, height: h)
        func capsule(_ rect: CGRect) -> CGPath {
            CGPath(roundedRect: rect, cornerWidth: rect.width / 2, cornerHeight: rect.width / 2, transform: nil)
        }
        let amber = i < 3
        if !compact {
            let foot = capsule(rect.offsetBy(dx: 0, dy: -7))
            shadow(foot, drop: 9, blur: 15, opacity: 0.58)
            fill(foot, [color(amber ? 0xe9a354 : 0xa494e5), color(amber ? 0xbf7537 : 0x7666ba)])
        }
        let face = capsule(rect)
        fill(face, amber ? [color(0xffdaab), color(0xffbe78), color(0xffad5e)]
                         : [color(0xded6ff), color(0xc1b3ff), color(0xb19aff)])
        if !compact {
            context.addPath(face)
            context.setStrokeColor(color(0xffffff, 0.36))
            context.setLineWidth(2)
            context.strokePath()
        }
    }
    return context.makeImage()!
}

for n in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let bitmap = NSBitmapImageRep(cgImage: drawIcon(side: n * scale))
        let name = "icon_\(n)x\(n)" + (scale == 2 ? "@2x" : "") + ".png"
        let png = bitmap.representation(using: .png, properties: [:])!
        try png.write(to: directory.appendingPathComponent(name), options: .atomic)
    }
}
