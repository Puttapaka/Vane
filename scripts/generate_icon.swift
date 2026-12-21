// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// App icon: the vent from the main window, half open with warm light behind it (AppIcon.icns).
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

    func gray(_ v: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(red: v, green: v, blue: v * 1.01, alpha: a) }
    func gradient(_ colors: [CGColor], _ stops: [CGFloat]) -> CGGradient {
        CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: stops)!
    }

    // Aluminium body
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()
    ctx.drawLinearGradient(
        gradient([gray(0.95), gray(0.76)], [0, 1]),
        start: CGPoint(x: 0, y: rect.maxY), end: CGPoint(x: 0, y: rect.minY), options: []
    )
    ctx.restoreGState()

    // Duct opening
    let duct = rect.insetBy(dx: rect.width * 0.13, dy: rect.width * 0.13)
    let ductPath = CGPath(roundedRect: duct, cornerWidth: rect.width * 0.11, cornerHeight: rect.width * 0.11, transform: nil)
    ctx.saveGState()
    ctx.addPath(ductPath)
    ctx.clip()
    ctx.setFillColor(CGColor(red: 0.05, green: 0.045, blue: 0.045, alpha: 1))
    ctx.fill(duct)

    // Warm light behind the vanes, fading to the closed side
    ctx.drawLinearGradient(
        gradient([
            CGColor(red: 0.42, green: 0.13, blue: 0.07, alpha: 1),
            CGColor(red: 0.95, green: 0.48, blue: 0.20, alpha: 1),
            CGColor(red: 1.00, green: 0.76, blue: 0.48, alpha: 1),
            CGColor(red: 0.93, green: 0.42, blue: 0.17, alpha: 1),
            CGColor(red: 0.55, green: 0.17, blue: 0.08, alpha: 1)
        ], [0, 0.36, 0.60, 0.80, 1]),
        start: CGPoint(x: 0, y: duct.maxY), end: CGPoint(x: 0, y: duct.minY), options: []
    )
    ctx.drawLinearGradient(
        gradient([gray(0, 0), gray(0, 0), gray(0, 0.75)], [0, 0.35, 1]),
        start: CGPoint(x: duct.minX, y: 0), end: CGPoint(x: duct.maxX, y: 0), options: []
    )

    // Fewer, wider vanes at small sizes so each one stays legible.
    let count = size <= 32 ? 5 : 7
    let cell = duct.width / CGFloat(count)
    for i in 0..<count {
        let t = CGFloat(i) / CGFloat(count - 1)
        let open = max(0, min(1, (0.80 - t) / 0.55))
        let x = duct.minX + CGFloat(i) * cell

        // Vane
        let width = cell * (0.93 - 0.60 * open)
        let left = x + (cell - width) / 2
        let tilt = duct.height * 0.035 * open
        let face = CGMutablePath()
        face.move(to: CGPoint(x: left, y: duct.minY + tilt))
        face.addLine(to: CGPoint(x: left + width, y: duct.minY - tilt))
        face.addLine(to: CGPoint(x: left + width, y: duct.maxY + tilt))
        face.addLine(to: CGPoint(x: left, y: duct.maxY - tilt))
        face.closeSubpath()
        // Shadow thrown into the duct behind the vane
        ctx.saveGState()
        ctx.clip(to: CGRect(x: left + width, y: duct.minY, width: cell * 0.45, height: duct.height))
        ctx.drawLinearGradient(
            gradient([gray(0, 0.60 * open), gray(0, 0)], [0, 1]),
            start: CGPoint(x: left + width, y: 0), end: CGPoint(x: left + width + cell * 0.45, y: 0), options: []
        )
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(face)
        ctx.clip()
        let tone = 0.90 - 0.30 * open
        ctx.drawLinearGradient(
            gradient([gray(min(1, tone * 1.1)), gray(tone * 0.62)], [0, 1]),
            start: CGPoint(x: left, y: 0), end: CGPoint(x: left + width, y: 0), options: []
        )
        ctx.setFillColor(gray(1, 0.85))
        ctx.fill(CGRect(x: left, y: duct.minY, width: max(0.5, s * 0.004), height: duct.height))
        ctx.restoreGState()
    }

    // Shadow the body casts into the duct
    ctx.drawLinearGradient(
        gradient([gray(0, 0.55), gray(0, 0)], [0, 1]),
        start: CGPoint(x: 0, y: duct.maxY), end: CGPoint(x: 0, y: duct.maxY - duct.height * 0.12), options: []
    )
    ctx.restoreGState()

    // Light catching the lower lip of the opening
    ctx.saveGState()
    ctx.addPath(ductPath)
    ctx.setStrokeColor(gray(1, 0.55))
    ctx.setLineWidth(max(0.5, s * 0.004))
    ctx.strokePath()
    ctx.restoreGState()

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
