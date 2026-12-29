// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import VaneCore

/// The Mac taken apart: where each part stands, and how each is drawn.
///
/// Every layer is drawn flat in its own coordinates (330 by 230, like the case) and then tilted by `transform(at:)`.
/// It is an illustration, laid out to be readable. It is not a map of any one Mac.
struct MacModel: Equatable {
    /// How many fans are drawn. Macs have one or two.
    let fans: Int
    let hasBattery: Bool

    /// The picture's own size, before it is scaled to the window.
    static let size = CGSize(width: 810, height: 720)

    enum Layer: CaseIterable {
        case cooling, board, base

        /// Height of the layer's origin in the picture.
        var level: CGFloat {
            switch self {
            case .cooling: 108
            case .board: 252
            case .base: 396
            }
        }

        /// How far the layer moves down when the Mac is closed.
        var drop: CGFloat { self == .base ? 0 : Layer.base.level - level - (self == .board ? 5 : 15) }
    }

    static let zoom: CGFloat = 1.02

    static func transform(at level: CGFloat) -> CGAffineTransform {
        CGAffineTransform(a: 0.866 * zoom, b: 0.5 * zoom, c: -0.866 * zoom, d: 0.5 * zoom, tx: 280, ty: level)
    }

    static func place(_ point: CGPoint, on layer: Layer) -> CGPoint {
        point.applying(transform(at: layer.level))
    }

    /// Middle of the chip and its cold plate.
    var chip: CGPoint { CGPoint(x: fans > 1 ? 165 : 115, y: 65) }
    /// Middle of each fan's wheel.
    var wheels: [CGPoint] { fans > 1 ? [CGPoint(x: 56, y: 74), CGPoint(x: 274, y: 74)] : [CGPoint(x: 262, y: 74)] }
    static let wheelRadius: CGFloat = 49

    // MARK: - Where labels point

    var fanAnchor: CGPoint {
        let wheel = wheels[wheels.count - 1]
        return Self.place(CGPoint(x: wheel.x + 55, y: wheel.y - 6), on: .cooling)
    }
    var chipAnchor: CGPoint { Self.place(CGPoint(x: chip.x + 24, y: chip.y - 5), on: .board) }
    var batteryAnchor: CGPoint { Self.place(CGPoint(x: 306, y: 136), on: .board) }
}

/// Paint for the parts. Neutral or the material's own colour, so that a warm glow only ever means heat.
private enum Paint {
    static let caseTop = [Skin.dynamic(light: 0xF6F7F7, dark: 0x8E9194), Skin.dynamic(light: 0xD2D4D5, dark: 0x6C6F72), Skin.dynamic(light: 0xE9EAEA, dark: 0x84878A)]
    static let caseLeft = Skin.dynamic(light: 0x8B8D90, dark: 0x3C3E41)
    static let caseRight = Skin.dynamic(light: 0xA7A9AC, dark: 0x505356)
    static let trayRim = Skin.dynamic(light: 0x9A9C9F, dark: 0x3F4244)
    static let tray = [Skin.dynamic(light: 0xB3B5B7, dark: 0x4A4D50), Skin.dynamic(light: 0xCCCECF, dark: 0x5C5F62)]
    static let trayLine = Skin.dynamic(light: 0x8D8F92, dark: 0x7C7F83)
    static let slot = Skin.dynamic(light: 0x4B4D50, dark: 0x1D1E20)
    static let boardTop = Color(hex: 0x1D3A34)
    static let boardSide = Color(hex: 0x0E211D)
    static let trace = Color(hex: 0x4F7D70)
    static let contact = Color(hex: 0xC9B98A)
    static let package = Color(hex: 0x2B2E31)
    static let spreader = Color(hex: 0xC9CDD0)
    static let cell = Skin.dynamic(light: 0x3A3D41, dark: 0x33363A)
    static let copper = Color(hex: 0xC98257)
    static let copperSide = Color(hex: 0x7D4527)
    static let copperShine = Color(hex: 0xF0BD97)
    static let plate = [Color(hex: 0xF4F5F5), Color(hex: 0xCFD1D2), Color(hex: 0xE6E7E7)]
    static let housing = Color(hex: 0x2C2F32)
}

/// Drawing helpers. Coordinates are flat; the caller has already tilted the context.
private extension GraphicsContext {
    /// A block with rounded corners and real thickness: its left side in shade, its right side lit.
    func block(_ shape: Path, depth: Int, left: Color, right: Color) {
        let box = shape.boundingRect
        // The front corner of the shape divides the two sides we can see.
        let shading = Shading.linearGradient(
            Gradient(stops: [.init(color: left, location: 0.44), .init(color: right, location: 0.56)]),
            startPoint: CGPoint(x: box.maxX - box.height, y: box.maxY + box.height),
            endPoint: CGPoint(x: box.maxX + box.height, y: box.maxY - box.height)
        )
        // Straight down on screen is the same step along both axes here.
        // Half steps keep sharp corners straight on a sharp display.
        for step in stride(from: CGFloat(depth), to: 0, by: -0.5) {
            fill(shape.offsetBy(dx: step, dy: step), with: shading)
        }
    }

    func shadow(under shape: Path, by distance: CGFloat, blur: CGFloat, strength: Double) {
        drawLayer { layer in
            layer.addFilter(.blur(radius: blur))
            layer.fill(shape.offsetBy(dx: distance, dy: distance), with: .color(.black.opacity(strength)))
        }
    }

    func brushed(_ colours: [Color], in box: CGRect) -> Shading {
        .linearGradient(Gradient(colors: colours), startPoint: box.origin, endPoint: CGPoint(x: box.maxX, y: box.maxY))
    }
}

private func rounded(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ corner: CGFloat) -> Path {
    Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: corner)
}

/// One layer of the Mac, without the parts that move or change colour.
struct MacLayerView: View, Equatable {
    let model: MacModel
    let layer: MacModel.Layer
    /// The part of the picture that shows, and how large it is drawn.
    let crop: CGRect
    let scale: CGFloat

    var body: some View {
        Canvas { context, _ in
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -crop.minX, y: -crop.minY)
            context.concatenate(MacModel.transform(at: layer.level))
            switch layer {
            case .base: drawBase(in: context)
            case .board: drawBoard(in: context)
            case .cooling: drawCooling(in: context)
            }
        }
        .frame(width: crop.width * scale, height: crop.height * scale)
        .accessibilityHidden(true)
    }

    // MARK: - Case

    private func drawBase(in context: GraphicsContext) {
        let shell = rounded(0, 0, 330, 230, 20)
        context.shadow(under: shell, by: 24, blur: 13, strength: 0.38)
        context.block(shell, depth: 13, left: Paint.caseLeft, right: Paint.caseRight)
        context.fill(shell, with: context.brushed(Paint.caseTop, in: shell.boundingRect))
        // The inside is lower than the rim, so the far walls show as a dark edge.
        context.fill(rounded(9, 9, 312, 212, 13), with: .color(Paint.trayRim))
        let tray = rounded(12, 12, 309, 209, 12)
        context.fill(tray, with: context.brushed(Paint.tray, in: tray.boundingRect))

        for wheel in model.wheels {
            for index in 0..<15 {
                context.fill(rounded(wheel.x - 50 + CGFloat(index) * 7, 16, 3.4, 22, 1.7), with: .color(Paint.slot))
            }
        }
        for place in [CGPoint(x: 26, y: 206), CGPoint(x: 306, y: 206), CGPoint(x: 165, y: 62)] {
            let post = CGRect(x: place.x - 5, y: place.y - 5, width: 10, height: 10)
            context.fill(Path(ellipseIn: post), with: .color(Paint.trayLine))
            context.fill(Path(ellipseIn: post.insetBy(dx: 2.8, dy: 2.8)), with: .color(Paint.slot))
        }
        if model.hasBattery {
            for index in 0..<3 {
                context.stroke(rounded(24 + CGFloat(index) * 98, 126, 90, 84, 6), with: .color(Paint.trayLine), lineWidth: 1.3)
            }
        }
    }

    // MARK: - Logic board and battery

    private func drawBoard(in context: GraphicsContext) {
        if model.hasBattery {
            for index in 0..<3 {
                let cell = rounded(22 + CGFloat(index) * 98, 128, 90, 82, 8)
                context.shadow(under: cell, by: 16, blur: 9, strength: 0.24)
                context.block(cell, depth: 9, left: Color(hex: 0x17191B), right: Color(hex: 0x24272A))
                context.fill(cell, with: .color(Paint.cell))
                context.stroke(cell, with: .color(.white.opacity(0.14)), lineWidth: 1)
                context.fill(rounded(29 + CGFloat(index) * 98, 135, 76, 68, 4), with: .color(.white.opacity(0.045)))
                context.stroke(rounded(29 + CGFloat(index) * 98, 135, 76, 68, 4), with: .color(.white.opacity(0.18)), lineWidth: 1.1)
            }
        }

        // With two fans the board is a narrower piece between them.
        let two = model.fans > 1
        let left: CGFloat = two ? 112 : 20, right: CGFloat = two ? 218 : 210
        var board = Path()
        if two {
            board = rounded(left, 18, right - left, 98, 2)
        } else {
            board.addLines([
                CGPoint(x: left, y: 18), CGPoint(x: 196, y: 18), CGPoint(x: 196, y: 50),
                CGPoint(x: right, y: 50), CGPoint(x: right, y: 116), CGPoint(x: left, y: 116)
            ])
            board.closeSubpath()
        }
        context.shadow(under: board, by: 14, blur: 9, strength: 0.28)
        context.block(board, depth: 5, left: Paint.boardSide, right: Color(hex: 0x16302A))
        context.fill(board, with: .color(Paint.boardTop))
        context.stroke(board, with: .color(.white.opacity(0.10)), lineWidth: 0.8)

        // Copper runs from the chip to the edges, each turning at 45 degrees like a routed board.
        let chip = model.chip
        var copper = Path(), vias = Path()
        for index in 0..<11 {
            let y = 28 + CGFloat(index) * 7.6
            let toChip = chip.y + (CGFloat(index) - 5) * 4.6
            for side in [-1.0, 1.0] {
                let edge = side < 0 ? left + 6 + CGFloat((index * 7) % 12) : (index < 3 && !two ? 188 : right - 6) - CGFloat((index * 5) % 9)
                let start = chip.x + side * 31
                let bend = start + side * (two ? 3 : 7 + CGFloat(index % 4) * 4)
                copper.move(to: CGPoint(x: start, y: toChip))
                copper.addLine(to: CGPoint(x: bend, y: toChip))
                let run = min(abs(y - toChip), abs(edge - bend))
                copper.addLine(to: CGPoint(x: bend + side * run, y: toChip + (y > toChip ? run : -run)))
                copper.addLine(to: CGPoint(x: edge, y: toChip + (y > toChip ? run : -run)))
                let end = toChip + (y > toChip ? run : -run)
                vias.addEllipse(in: CGRect(x: edge - 1.5, y: end - 1.5, width: 3, height: 3))
            }
        }
        context.stroke(copper, with: .color(Paint.trace.opacity(0.85)), lineWidth: 1)
        context.fill(vias, with: .color(Paint.trace))
        for x in stride(from: left + 10, to: right - 8, by: 9) {
            context.fill(rounded(x, 105, 5, 7, 1), with: .color(Paint.contact))
        }

        func part(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, depth: Int = 4) {
            let shape = rounded(x, y, width, height, 2)
            context.block(shape, depth: depth, left: Color(hex: 0x0D0E0F), right: Color(hex: 0x1B1D1F))
            context.fill(shape, with: .color(Paint.package))
            context.stroke(shape, with: .color(.white.opacity(0.13)), lineWidth: 0.7)
            context.fill(Path(ellipseIn: CGRect(x: x + 3, y: y + 3, width: 2, height: 2)), with: .color(.white.opacity(0.35)))
        }
        if two {
            part(chip.x - 48, 40, 11, 18); part(chip.x - 48, 66, 11, 18)
            part(chip.x + 37, 40, 11, 18); part(chip.x + 37, 66, 11, 18)
        } else {
            part(28, 26, 18, 18, depth: 3); part(28, 56, 24, 30)
            part(160, 56, 24, 17); part(160, 82, 24, 17)
        }

        // The metal frame round the chip. The chip itself is drawn by `ChipFace`, because its colour changes.
        let frame = rounded(chip.x - 31, chip.y - 31, 62, 62, 4)
        context.block(frame, depth: 5, left: Color(hex: 0x65696D), right: Color(hex: 0x8A8E92))
        context.fill(frame, with: .color(Paint.spreader))
        context.stroke(frame, with: .color(.white.opacity(0.5)), lineWidth: 0.8)
    }

    // MARK: - Fans, heat pipe and cold plate

    private func drawCooling(in context: GraphicsContext) {
        let chip = model.chip
        var pipe = Path(), shine = Path()
        for wheel in model.wheels {
            let side: CGFloat = wheel.x > chip.x ? 1 : -1
            let start = chip.x + (model.fans > 1 ? side * 12 : 0)
            for (dx, dy) in [(CGFloat(0), CGFloat(0)), (-2, -2.6)] {
                var line = Path()
                line.move(to: CGPoint(x: start + dx, y: chip.y))
                line.addLine(to: CGPoint(x: start + dx, y: 34 + dy))
                line.addQuadCurve(to: CGPoint(x: start + side * 14 + dx, y: 20 + dy), control: CGPoint(x: start + dx, y: 20 + dy))
                line.addLine(to: CGPoint(x: wheel.x + side * 50, y: 20 + dy))
                if dx == 0 { pipe.addPath(line) } else { shine.addPath(line) }
            }
        }
        for step in stride(from: 4, to: 0, by: -1) {
            context.stroke(pipe.offsetBy(dx: CGFloat(step), dy: CGFloat(step)), with: .color(Paint.copperSide), style: StrokeStyle(lineWidth: 13, lineCap: .round))
        }
        context.stroke(pipe, with: .color(Paint.copper), style: StrokeStyle(lineWidth: 13, lineCap: .round))
        context.stroke(shine, with: .color(Paint.copperShine), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))

        let plate = rounded(chip.x - 31, chip.y - 23, 62, 56, 5)
        context.block(plate, depth: 4, left: Color(hex: 0x74777A), right: Color(hex: 0x9A9DA0))
        context.fill(plate, with: context.brushed(Paint.plate, in: plate.boundingRect))
        context.stroke(plate, with: .color(.white.opacity(0.6)), lineWidth: 0.8)
        for x in [-24.0, 24.0] {
            for y in [-16.0, 26.0] {
                let screw = CGRect(x: chip.x + x - 3.6, y: chip.y + y - 3.6, width: 7.2, height: 7.2)
                context.fill(Path(ellipseIn: screw), with: .color(Color(hex: 0x6D7073)))
                context.fill(Path(ellipseIn: screw.insetBy(dx: 1.9, dy: 1.9)), with: .color(Color(hex: 0x3C3F42)))
            }
        }

        for wheel in model.wheels {
            // A round blower that opens into a straight duct at the back of the Mac.
            func duct(_ inset: CGFloat) -> Path {
                var path = Path()
                let r = 56 - inset
                path.move(to: CGPoint(x: wheel.x - r, y: 18 + inset))
                path.addLine(to: CGPoint(x: wheel.x + r, y: 18 + inset))
                path.addLine(to: CGPoint(x: wheel.x + r, y: wheel.y))
                path.addArc(center: wheel, radius: r, startAngle: .zero, endAngle: .degrees(180), clockwise: false)
                path.closeSubpath()
                return path
            }
            context.block(duct(0), depth: 13, left: Color(hex: 0x0B0C0D), right: Color(hex: 0x1C1E20))
            context.fill(duct(0), with: .color(Paint.housing))
            context.stroke(duct(0.6), with: .color(.white.opacity(0.22)), lineWidth: 0.9)
            context.stroke(duct(4), with: .color(.white.opacity(0.10)), lineWidth: 1)
            for x in [-47.0, 47.0] {
                context.fill(Path(ellipseIn: CGRect(x: wheel.x + x - 2.6, y: 25, width: 5.2, height: 5.2)), with: .color(Color(hex: 0x6D7277)))
            }
            // Drawn at rest here too, in case the graphics chip cannot draw the moving wheel.
            let radius = MacModel.wheelRadius
            context.fill(Path(ellipseIn: CGRect(x: wheel.x - radius, y: wheel.y - radius, width: radius * 2, height: radius * 2)), with: .color(Color(hex: 0x070808)))
            context.fill(Path(ellipseIn: CGRect(x: wheel.x - 18, y: wheel.y - 18, width: 36, height: 36)), with: .color(Color(hex: 0x474C51)))

            // Thin fins across the opening.
            for index in 0..<23 {
                let fin = CGRect(x: wheel.x - 56 + CGFloat(index) * 5, y: 3, width: 2.3, height: 14)
                context.fill(Path(fin.offsetBy(dx: 3, dy: 3)), with: .color(Color(hex: 0x74777A)))
                context.fill(Path(fin), with: .color(Color(hex: 0xC6CACD)))
            }
        }
    }
}

/// The chip, coloured by its temperature. Its blocks match the cores of the Mac Vane runs on.
struct ChipFace: View, Equatable {
    let model: MacModel
    let cpu: Double
    let gpu: Double
    let crop: CGRect
    let scale: CGFloat

    var body: some View {
        // A canvas no larger than the chip, because it is drawn again when a temperature changes.
        let box = CGRect(x: model.chip.x - 24, y: model.chip.y - 24, width: 48, height: 48)
        let bounds = box.applying(MacModel.transform(at: MacModel.Layer.board.level)).insetBy(dx: -2, dy: -2)
        Canvas { context, _ in
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -bounds.minX, y: -bounds.minY)
            context.concatenate(MacModel.transform(at: MacModel.Layer.board.level))
            let halves = [
                (CGRect(x: box.minX, y: box.minY, width: box.width, height: 25), cpu),
                (CGRect(x: box.minX, y: box.minY + 25, width: box.width, height: 23), gpu)
            ]
            context.clip(to: Path(roundedRect: box, cornerRadius: 2))
            for (half, celsius) in halves {
                context.fill(Path(half.insetBy(dx: 0, dy: -0.5)), with: .color(Heat.color(celsius)))
            }
            let chip = ChipInfo.current
            let cores = Self.rows(chip.cpuCores.isEmpty ? [4, 6] : chip.cpuCores)
            blocks(cores[0], in: CGRect(x: box.minX + 3, y: box.minY + 3, width: 42, height: 11), context: context)
            blocks(cores[1], in: CGRect(x: box.minX + 3, y: box.minY + 16, width: 42, height: 7), context: context)
            let graphics = Self.rows([chip.gpuCores ?? 10])
            blocks(graphics[0], in: CGRect(x: box.minX + 3, y: box.minY + 27, width: 42, height: 8), context: context)
            blocks(graphics[1], in: CGRect(x: box.minX + 3, y: box.minY + 37, width: 42, height: 8), context: context)
            // Light from the upper left, as on the other parts.
            context.fill(Path(box), with: .linearGradient(
                Gradient(colors: [.white.opacity(0.24), .clear, .black.opacity(0.10)]),
                startPoint: box.origin, endPoint: CGPoint(x: box.maxX, y: box.maxY)
            ))
        }
        .frame(width: bounds.width * scale, height: bounds.height * scale)
        .offset(x: (bounds.minX - crop.minX) * scale, y: (bounds.minY - crop.minY) * scale)
        .accessibilityHidden(true)
    }

    /// Two rows, never with more blocks than can be told apart.
    static func rows(_ cores: [Int]) -> [Int] {
        let first = cores.first ?? 0
        let pair = cores.count > 1 ? [first, cores.dropFirst().reduce(0, +)] : [(first + 1) / 2, first / 2]
        return pair.map { min(20, max(1, $0)) }
    }

    private func blocks(_ count: Int, in area: CGRect, context: GraphicsContext) {
        let gap = min(1.6, area.width / CGFloat(count) * 0.22)
        let width = (area.width - gap * CGFloat(count - 1)) / CGFloat(count)
        for index in 0..<count {
            let block = Path(CGRect(x: area.minX + CGFloat(index) * (width + gap), y: area.minY, width: width, height: area.height))
            context.fill(block, with: .color(.black.opacity(0.10)))
            context.stroke(block, with: .color(.black.opacity(0.30)), lineWidth: 0.7)
        }
    }
}
