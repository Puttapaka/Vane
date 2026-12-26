// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// App icon: air bending around a hot part, as in the main window (AppIcon.icns).
let args = CommandLine.arguments
let outputPath = args.count > 1 ? args[1] : "build/AppIcon.icns"
let outputURL = URL(fileURLWithPath: outputPath)
try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

func renderIconImage(size: Int) -> CGImage? {
    let s = CGFloat(size)
    let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    let inset = s * 0.095
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let corner = rect.width * 0.225
    let bgPath = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)

    typealias RGB = (CGFloat, CGFloat, CGFloat)
    func color(_ c: RGB, _ alpha: CGFloat = 1) -> CGColor { CGColor(red: c.0, green: c.1, blue: c.2, alpha: alpha) }
    func blend(_ a: RGB, _ b: RGB, _ t: CGFloat) -> RGB { (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t) }
    let slate: RGB = (0.42, 0.55, 0.61), sea: RGB = (0.27, 0.62, 0.65), amber: RGB = (0.95, 0.62, 0.24), ember: RGB = (0.90, 0.36, 0.15)
    // warmth 0...1: slate, sea, amber, ember
    func heat(_ w: CGFloat) -> RGB {
        w < 0.35 ? blend(slate, sea, w / 0.35) : w < 0.7 ? blend(sea, amber, (w - 0.35) / 0.35) : blend(amber, ember, min(1, (w - 0.7) / 0.3))
    }

    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()
    ctx.drawLinearGradient(
        CGGradient(colorsSpace: cs, colors: [color((0.99, 1, 1)), color((0.84, 0.89, 0.91))] as CFArray, locations: [0, 1])!,
        start: CGPoint(x: 0, y: rect.maxY), end: CGPoint(x: 0, y: rect.minY), options: []
    )

    // Fewer, thicker lines at small sizes so the bend stays legible.
    let center = CGPoint(x: rect.minX + rect.width * 0.47, y: rect.midY)
    let radius = rect.width * (size <= 32 ? 0.21 : 0.20)
    let count = size <= 32 ? 6 : size <= 64 ? 10 : 16
    let weight = rect.width * (size <= 32 ? 0.050 : size <= 64 ? 0.030 : 0.019)
    let wall = (radius + weight * 1.7) * (radius + weight * 1.7)
    ctx.setLineWidth(weight)
    ctx.setLineCap(.round)
    let step = rect.width / 150
    for index in 0..<count {
        var point = CGPoint(x: rect.minX - step, y: rect.minY + rect.height * (CGFloat(index) + 0.5) / CGFloat(count))
        var warmth: CGFloat = 0
        while point.x < rect.maxX + step {
            let dx = point.x - center.x, dy = point.y - center.y
            let squared = max(dx * dx + dy * dy, wall)
            let u = 1 - wall * (dx * dx - dy * dy) / (squared * squared)
            let v = -2 * wall * dx * dy / (squared * squared)
            let length = max(0.05, (u * u + v * v).squareRoot())
            let next = CGPoint(x: point.x + u / length * step, y: point.y + v / length * step)
            let closeness = max(0, 1 - (squared.squareRoot() - radius) / (rect.width * 0.24))
            warmth = min(1, warmth + closeness * closeness * 0.035)
            ctx.setStrokeColor(color(heat(warmth)))
            ctx.move(to: point)
            ctx.addLine(to: next)
            ctx.strokePath()
            point = next
        }
    }

    // The part
    let disc = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: color((0.08, 0.16, 0.20), 0.35))
    ctx.setFillColor(color(ember))
    ctx.fillEllipse(in: disc)
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    if size > 32 {
        ctx.setStrokeColor(color((1, 1, 1), 0.55))
        ctx.setLineWidth(rect.width * 0.010)
        ctx.strokeEllipse(in: disc.insetBy(dx: rect.width * 0.022, dy: rect.width * 0.022))
    }
    ctx.restoreGState()

    // Hairline edge, so the pale icon holds its shape on white.
    ctx.addPath(bgPath)
    ctx.setStrokeColor(color((0.10, 0.18, 0.22), 0.16))
    ctx.setLineWidth(max(0.5, s * 0.004))
    ctx.strokePath()

    return ctx.makeImage()
}

let sizes = [16, 32, 64, 128, 256, 512, 1024]
guard let destination = CGImageDestinationCreateWithURL(
    outputURL as CFURL,
    UTType.icns.identifier as CFString,
    sizes.count,
    nil
) else {
    fputs("Failed to create ICNS destination\n", stderr)
    exit(1)
}

for px in sizes {
    if let img = renderIconImage(size: px) {
        CGImageDestinationAddImage(destination, img, nil)
    }
}

guard CGImageDestinationFinalize(destination) else {
    fputs("Failed to finalize ICNS\n", stderr)
    exit(1)
}
print("Generated \(outputURL.path)")
