// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// App icon: the fan from the main window, blowing warm air out through its fins (AppIcon.icns).
let args = CommandLine.arguments
let outputPath = args.count > 1 ? args[1] : "build/AppIcon.icns"
let outputURL = URL(fileURLWithPath: outputPath)
try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

extension CGPath {
    /// Moved straight down on screen, which is the same step along both axes once tilted.
    func shifted(_ step: CGFloat) -> CGPath {
        var move = CGAffineTransform(translationX: step, y: step)
        return copy(using: &move) ?? self
    }
}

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

    func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
    func gradient(_ colors: [CGColor], _ places: [CGFloat]) -> CGGradient {
        CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: places)!
    }

    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()
    ctx.drawRadialGradient(
        gradient([color(0xFAFAF9), color(0xCDCDCB)], [0, 1]),
        startCenter: CGPoint(x: rect.midX, y: rect.midY + s * 0.08), startRadius: 0,
        endCenter: CGPoint(x: rect.midX, y: rect.midY), endRadius: rect.width * 0.72, options: .drawsAfterEndLocation
    )

    // The fan lies flat in its own coordinates, 0 to 112 across, and is tilted like the Mac in the window.
    let zoom = rect.width / 226 * (size <= 32 ? 1.16 : 1)
    let tilt = CGAffineTransform(
        a: 0.866 * zoom, b: -0.5 * zoom, c: -0.866 * zoom, d: -0.5 * zoom,
        tx: rect.midX - rect.width * 0.105, ty: rect.midY + rect.height * 0.16
    )
    func duct(_ inset: CGFloat = 0) -> CGPath {
        let path = CGMutablePath()
        let r = 56 - inset
        path.move(to: CGPoint(x: 56 - r, y: inset))
        path.addLine(to: CGPoint(x: 56 + r, y: inset))
        path.addLine(to: CGPoint(x: 56 + r, y: 56))
        path.addArc(center: CGPoint(x: 56, y: 56), radius: r, startAngle: 0, endAngle: .pi, clockwise: false)
        path.closeSubpath()
        return path
    }

    // Warm air leaving through the fins.
    ctx.saveGState()
    ctx.concatenate(tilt)
    let streams = size <= 32 ? 3 : 6
    for index in 0..<streams {
        let share = (CGFloat(index) + 0.5) / CGFloat(streams)
        let x = 4 + 104 * share
        let reach = 84 + 18 * sin(CGFloat(index) * 2.1 + 0.6)
        let half = 104 / CGFloat(streams) * 0.36
        // A soft ribbon with a slight bend, fading as it goes.
        let stream = CGMutablePath()
        let bend = (share - 0.5) * 30
        stream.move(to: CGPoint(x: x - half, y: -6))
        stream.addQuadCurve(to: CGPoint(x: x - half + bend, y: -reach), control: CGPoint(x: x - half, y: -reach * 0.5))
        stream.addLine(to: CGPoint(x: x + half + bend, y: -reach))
        stream.addQuadCurve(to: CGPoint(x: x + half, y: -6), control: CGPoint(x: x + half, y: -reach * 0.5))
        stream.closeSubpath()
        ctx.saveGState()
        ctx.addPath(stream)
        ctx.clip()
        ctx.drawLinearGradient(gradient([color(0xE0531F), color(0xF08A3C), color(0xF5B468, 0)], [0, 0.42, 1]), start: CGPoint(x: x, y: -6), end: CGPoint(x: x, y: -reach), options: [])
        ctx.restoreGState()
    }
    ctx.restoreGState()

    // Body, drawn in steps from the bottom up.
    ctx.saveGState()
    ctx.concatenate(tilt)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.03), blur: s * 0.05, color: color(0x000000, 0.45))
    ctx.addPath(duct().shifted(18))
    ctx.setFillColor(color(0x101112))
    ctx.fillPath()
    ctx.restoreGState()
    for step in stride(from: CGFloat(18), to: 0, by: -0.5) {
        ctx.addPath(duct().shifted(step))
        ctx.setFillColor(color(0x111213))
        ctx.fillPath()
    }
    if size > 32 {
        for index in 0..<19 {
            ctx.setFillColor(color(0x8A8E92))
            ctx.fill(CGRect(x: 2 + CGFloat(index) * 6, y: -12, width: 3, height: 14).offsetBy(dx: 2, dy: 2))
            ctx.setFillColor(color(0xDADDDF))
            ctx.fill(CGRect(x: 2 + CGFloat(index) * 6, y: -12, width: 3, height: 14))
        }
    }
    ctx.addPath(duct())
    ctx.setFillColor(color(0x34383B))
    ctx.fillPath()
    ctx.addPath(duct(1))
    ctx.setStrokeColor(color(0xFFFFFF, 0.28))
    ctx.setLineWidth(1.4)
    ctx.strokePath()

    // The wheel. Fewer, thicker blades at small sizes.
    let middle = CGPoint(x: 56, y: 56)
    ctx.setFillColor(color(0x070808))
    ctx.fillEllipse(in: CGRect(x: 7, y: 7, width: 98, height: 98))
    let blades = size <= 32 ? 7 : size <= 64 ? 11 : 17
    ctx.setLineWidth(size <= 32 ? 9 : size <= 64 ? 6.5 : 4.6)
    ctx.setLineCap(.round)
    for index in 0..<blades {
        let angle = CGFloat(index) / CGFloat(blades) * 2 * .pi
        func point(_ radius: CGFloat, _ turn: CGFloat) -> CGPoint {
            CGPoint(x: middle.x + radius * cos(angle + turn), y: middle.y + radius * sin(angle + turn))
        }
        let light = 0.62 + 0.30 * cos(angle + 2.6)
        ctx.setStrokeColor(CGColor(red: light, green: light * 1.02, blue: light * 1.04, alpha: 1))
        ctx.move(to: point(20, 0))
        ctx.addCurve(to: point(43, -0.62), control1: point(28, -0.06), control2: point(37, -0.28))
        ctx.strokePath()
    }
    ctx.setFillColor(color(0x54595E))
    ctx.fillEllipse(in: CGRect(x: 36, y: 36, width: 40, height: 40))
    ctx.setStrokeColor(color(0xA9AFB4))
    ctx.setLineWidth(1.8)
    ctx.strokeEllipse(in: CGRect(x: 37.5, y: 37.5, width: 37, height: 37))
    ctx.setFillColor(color(0xE6E9EB))
    ctx.fillEllipse(in: CGRect(x: 51, y: 51, width: 10, height: 10))
    ctx.restoreGState()
    ctx.restoreGState()

    // Hairline edge, so the pale icon holds its shape on white.
    ctx.addPath(bgPath)
    ctx.setStrokeColor(color(0x1B1C1D, 0.16))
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
