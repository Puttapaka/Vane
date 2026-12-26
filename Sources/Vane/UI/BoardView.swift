// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import VaneCore

/// Where everything stands in the tunnel. Air, board and parts are all drawn from this one layout, so what looks
/// solid is solid to the air. Laid out for clear airflow; not a map of any one Mac.
struct BoardLayout: Equatable {
    struct Placed: Equatable, Identifiable {
        let id: String
        let frame: CGRect
    }

    let size: CGSize
    let compact: Bool
    /// One design point, scaled to the tunnel.
    let unit: CGFloat
    /// The part of each component that carries its reading.
    let chips: [Placed]
    let fins: [CGRect]
    /// The heat sink bodies the fins stand on.
    let sinks: [CGRect]
    let memory: [CGRect]
    /// Battery cells above and below the one with the reading.
    let spareCells: [CGRect]

    init(size: CGSize, sensors: [String], compact: Bool) {
        self.size = size
        self.compact = compact
        let unit = compact ? size.height / 346 * 1.18 : min(size.height / 346, size.width / 820)
        self.unit = unit

        func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, dx: CGFloat = 0, dy: CGFloat = 0) -> CGRect {
            CGRect(
                x: size.width * x + (dx - width / 2) * unit,
                y: size.height * y + (dy - height / 2) * unit,
                width: width * unit,
                height: height * unit
            )
        }

        var chips: [Placed] = []
        var fins: [CGRect] = []
        var sinks: [CGRect] = []
        var memory: [CGRect] = []
        var cells: [CGRect] = []

        func sink(_ x: CGFloat, _ y: CGFloat, chip: CGFloat, width: CGFloat, count: Int) {
            guard !compact else { return }
            let reach = chip / 2 + 7 + CGFloat(count) * 9
            sinks.append(rect(x, y, width, reach * 2 + 2))
            for index in 0..<count {
                let offset = chip / 2 + 12 + CGFloat(index) * 9
                fins.append(rect(x, y, width, 2.5, dy: -offset))
                fins.append(rect(x, y, width, 2.5, dy: offset))
            }
        }

        if sensors.contains("cpu") {
            chips.append(Placed(id: "cpu", frame: rect(0.325, 0.5, 112, 112)))
            sink(0.325, 0.5, chip: 112, width: 98, count: 4)
        }
        if sensors.contains("gpu") {
            chips.append(Placed(id: "gpu", frame: rect(0.572, 0.745, 122, 98)))
            sink(0.572, 0.745, chip: 98, width: 106, count: 2)
        }
        if sensors.contains("soc") {
            chips.append(Placed(id: "soc", frame: rect(0.572, 0.245, 98, 98, dx: -26)))
            memory.append(rect(0.572, 0.245, 34, 40, dx: 58, dy: -29))
            memory.append(rect(0.572, 0.245, 34, 40, dx: 58, dy: 29))
        }
        if sensors.contains("battery") {
            chips.append(Placed(id: "battery", frame: rect(0.855, 0.5, 138, 74)))
            cells.append(rect(0.855, 0.5, 138, 62, dy: -95))
            cells.append(rect(0.855, 0.5, 138, 62, dy: 95))
        }
        self.chips = chips
        self.fins = fins
        self.sinks = sinks
        self.memory = memory
        self.spareCells = cells
    }

    func frame(_ id: String) -> CGRect? { chips.first { $0.id == id }?.frame }

    func corner(_ id: String) -> CGFloat { (id == "battery" ? 9 : 5) * unit }

    /// What moving air has to get past, down to the gaps between fins, memory and battery cells.
    func obstacles(celsius: [String: Double]) -> [AirflowPart] {
        // Less air squeezes between stacked parts than would head straight for the gap.
        func between(_ frame: CGRect, _ middle: CGFloat) -> CGPoint {
            CGPoint(x: frame.midX, y: middle + (frame.midY - middle) * 0.76)
        }
        let batteryMiddle = frame("battery")?.midY ?? 0
        let memoryMiddle = frame("soc")?.midY ?? 0
        return chips.map { part($0.frame, corner($0.id), celsius[$0.id]) }
            + memory.map { part($0, 3 * unit, nil, divide: between($0, memoryMiddle)) }
            + spareCells.map { part($0, corner("battery"), celsius["battery"], divide: between($0, batteryMiddle)) }
            + fins.map { part($0, 1, nil, isFin: true) }
    }

    /// Rising air is too slow for narrow gaps: it goes round each group as one, and behind the fins.
    func stillObstacles(celsius: [String: Double]) -> [AirflowPart] {
        chips.map { chip in
            let group = chip.id == "battery" ? spareCells : chip.id == "soc" ? memory : []
            return part(group.reduce(chip.frame) { $0.union($1) }, corner(chip.id), celsius[chip.id])
        }
    }

    private func part(
        _ frame: CGRect,
        _ corner: CGFloat,
        _ celsius: Double?,
        isFin: Bool = false,
        divide: CGPoint? = nil
    ) -> AirflowPart {
        AirflowPart(
            center: CGPoint(x: frame.midX, y: frame.midY),
            size: frame.size,
            corner: corner,
            celsius: celsius,
            isFin: isFin,
            divide: divide
        )
    }
}

/// The logic board under the air: copper runs, vias and small parts. Neutral, so colour still only means heat.
struct BoardView: View, Equatable {
    let layout: BoardLayout

    var body: some View {
        Canvas { context, size in
            let u = layout.unit
            let board = outline(size)
            context.fill(board, with: .color(Skin.board))
            context.stroke(board, with: .color(Skin.trace), lineWidth: 1)

            context.drawLayer { layer in
                layer.clip(to: board)
                drawBreakouts(in: &layer)
            }
            drawRuns(in: &context)
            if !layout.compact { drawSmallParts(in: &context) }
            for sink in layout.sinks {
                let plate = Path(roundedRect: sink.insetBy(dx: -5 * u, dy: 0), cornerRadius: 3 * u)
                context.fill(plate, with: .color(Skin.sink))
                context.stroke(plate, with: .color(Skin.trace), lineWidth: 1)
            }
        }
        .accessibilityHidden(true)
    }

    /// The board stops short of the battery bay, with a step cut out of two corners as real ones have.
    private func outline(_ size: CGSize) -> Path {
        let u = layout.unit
        let left = size.width * 0.17, right = size.width * 0.715
        let top = 9 * u, bottom = size.height - 9 * u
        let points = [
            CGPoint(x: left + 74 * u, y: top), CGPoint(x: right, y: top),
            CGPoint(x: right, y: bottom),
            CGPoint(x: left + 48 * u, y: bottom), CGPoint(x: left + 48 * u, y: bottom - 44 * u),
            CGPoint(x: left, y: bottom - 44 * u), CGPoint(x: left, y: top + 58 * u),
            CGPoint(x: left + 74 * u, y: top + 58 * u)
        ]
        var path = Path()
        path.move(to: CGPoint(x: (points[0].x + points[1].x) / 2, y: top))
        for index in points.indices {
            path.addArc(
                tangent1End: points[(index + 1) % points.count],
                tangent2End: points[(index + 2) % points.count],
                radius: 6 * u
            )
        }
        path.closeSubpath()
        return path
    }

    /// Evenly pitched copper between two chips, turning at 45° like routed board traces.
    private func bus(_ from: CGPoint, _ to: CGPoint, count: Int, pitch: CGFloat, turn: CGFloat) -> Path {
        var path = Path()
        let down: CGFloat = to.y > from.y ? 1 : -1
        for index in 0..<count {
            let shift = (CGFloat(index) - CGFloat(count - 1) / 2) * pitch
            let start = CGPoint(x: from.x, y: from.y + shift)
            let end = CGPoint(x: to.x, y: to.y + shift)
            let drop = abs(end.y - start.y)
            let bend = from.x + (to.x - from.x) * turn - drop / 2 - shift * down * 0.414
            path.move(to: start)
            path.addLine(to: CGPoint(x: bend, y: start.y))
            path.addLine(to: CGPoint(x: bend + drop, y: end.y))
            path.addLine(to: end)
        }
        return path
    }

    private func drawRuns(in context: inout GraphicsContext) {
        let u = layout.unit
        let count = layout.compact ? 4 : 9
        let pitch = (layout.compact ? 7 : 4.5) * u
        let thin = StrokeStyle(lineWidth: max(0.8, 1.3 * u), lineJoin: .round)
        let cpu = layout.frame("cpu"), gpu = layout.frame("gpu"), soc = layout.frame("soc")

        if let cpu, let soc {
            let run = bus(CGPoint(x: cpu.maxX, y: cpu.midY - 26 * u), CGPoint(x: soc.minX, y: soc.midY + 12 * u), count: count, pitch: pitch, turn: 0.5)
            context.stroke(run, with: .color(Skin.trace), style: thin)
        }
        if let cpu, let gpu {
            let run = bus(CGPoint(x: cpu.maxX, y: cpu.midY + 26 * u), CGPoint(x: gpu.minX, y: gpu.midY - 12 * u), count: count, pitch: pitch, turn: 0.5)
            context.stroke(run, with: .color(Skin.trace), style: thin)
        }
        if let soc, let gpu {
            var run = Path()
            for index in 0..<count {
                let x = soc.midX + (CGFloat(index) - CGFloat(count - 1) / 2) * pitch
                run.move(to: CGPoint(x: x, y: soc.maxY))
                run.addLine(to: CGPoint(x: x, y: gpu.minY))
            }
            context.stroke(run, with: .color(Skin.trace), style: thin)
        }
        if let battery = layout.frame("battery") {
            // The battery feeds the board through a wide pair and a connector.
            let edge = layout.size.width * 0.715
            var run = Path()
            for side in [-1.0, 1.0] {
                let y = battery.midY + side * 9 * u
                run.move(to: CGPoint(x: edge - 26 * u, y: y))
                run.addLine(to: CGPoint(x: battery.minX, y: y))
            }
            context.stroke(run, with: .color(Skin.traceStrong), lineWidth: 7 * u)
            let plug = CGRect(x: edge - 34 * u, y: battery.midY - 20 * u, width: 20 * u, height: 40 * u)
            context.fill(Path(roundedRect: plug, cornerRadius: 2 * u), with: .color(Skin.component))
            for index in 0..<5 {
                let pin = CGRect(x: plug.minX + 4 * u, y: plug.minY + (5 + CGFloat(index) * 6.6) * u, width: 12 * u, height: 3 * u)
                context.fill(Path(pin), with: .color(Skin.contact))
            }
        }
    }

    /// Short runs fanning out from every edge of a chip, each ending in a via.
    private func drawBreakouts(in context: inout GraphicsContext) {
        let u = layout.unit
        var copper = Path()
        var vias = Path()
        let pitch: CGFloat = layout.compact ? 13 : 8
        for chip in layout.chips where chip.id != "battery" {
            let frame = chip.frame
            for (isVertical, length) in [(true, frame.width), (false, frame.height)] {
                let count = Int(length / u / pitch)
                for side in [-1.0, 1.0] {
                    for index in 0..<count {
                        // Fixed pattern: varied enough to look routed, the same on every launch.
                        let seed = (index * 7 + (side > 0 ? 3 : 0) + (isVertical ? 5 : 0)) % 9
                        let straight = CGFloat(8 + seed * 3) * u + (isVertical && !layout.compact ? 34 * u : 0)
                        let along = (CGFloat(index) - CGFloat(count - 1) / 2) * pitch * u
                        let lean = (along > 0 ? 1.0 : -1.0) * CGFloat(4 + seed * 2) * u
                        func point(_ out: CGFloat, _ across: CGFloat) -> CGPoint {
                            isVertical
                                ? CGPoint(x: frame.midX + across, y: frame.midY + side * (frame.height / 2 + out))
                                : CGPoint(x: frame.midX + side * (frame.width / 2 + out), y: frame.midY + across)
                        }
                        let end = point(straight + abs(lean), along + lean)
                        copper.move(to: point(0, along))
                        copper.addLine(to: point(straight, along))
                        copper.addLine(to: end)
                        let r = 2.2 * u
                        vias.addEllipse(in: CGRect(x: end.x - r, y: end.y - r, width: r * 2, height: r * 2))
                    }
                }
            }
        }
        context.stroke(copper, with: .color(Skin.trace), style: StrokeStyle(lineWidth: max(0.6, 1 * u), lineJoin: .round))
        context.fill(vias, with: .color(Skin.board))
        context.stroke(vias, with: .color(Skin.traceStrong), lineWidth: max(0.6, 1.1 * u))
    }

    /// Capacitors, coils, a controller chip and screw holes, in the free corners of the board.
    private func drawSmallParts(in context: inout GraphicsContext) {
        let u = layout.unit
        let left = layout.size.width * 0.17, right = layout.size.width * 0.715
        let bottom = layout.size.height

        func capacitor(_ x: CGFloat, _ y: CGFloat, upright: Bool = true) {
            let size = upright ? CGSize(width: 6 * u, height: 12 * u) : CGSize(width: 12 * u, height: 6 * u)
            let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
            context.fill(Path(frame), with: .color(Skin.component))
            let cap = upright ? CGSize(width: 6 * u, height: 3 * u) : CGSize(width: 3 * u, height: 6 * u)
            context.fill(Path(CGRect(origin: frame.origin, size: cap)), with: .color(Skin.contact))
            let far = CGPoint(x: frame.maxX - cap.width, y: frame.maxY - cap.height)
            context.fill(Path(CGRect(origin: far, size: cap)), with: .color(Skin.contact))
        }
        func coil(_ x: CGFloat, _ y: CGFloat) {
            let frame = CGRect(x: x, y: y, width: 21 * u, height: 21 * u)
            context.fill(Path(roundedRect: frame, cornerRadius: 3 * u), with: .color(Skin.component))
            context.stroke(Path(ellipseIn: frame.insetBy(dx: 4 * u, dy: 4 * u)), with: .color(Skin.contact), lineWidth: 1.2 * u)
        }
        func controller(_ x: CGFloat, _ y: CGFloat) {
            let frame = CGRect(x: x, y: y, width: 28 * u, height: 28 * u)
            for index in 0..<6 {
                let offset = (3 + CGFloat(index) * 4.1) * u
                context.fill(Path(CGRect(x: frame.minX - 3 * u, y: frame.minY + offset, width: 34 * u, height: 1.7 * u)), with: .color(Skin.contact))
                context.fill(Path(CGRect(x: frame.minX + offset, y: frame.minY - 3 * u, width: 1.7 * u, height: 34 * u)), with: .color(Skin.contact))
            }
            context.fill(Path(roundedRect: frame, cornerRadius: 2 * u), with: .color(Skin.component))
            context.fill(Path(ellipseIn: CGRect(x: frame.minX + 4 * u, y: frame.minY + 4 * u, width: 3 * u, height: 3 * u)), with: .color(Skin.contact))
        }
        func screw(_ x: CGFloat, _ y: CGFloat) {
            let ring = CGRect(x: x - 8 * u, y: y - 8 * u, width: 16 * u, height: 16 * u)
            context.fill(Path(ellipseIn: ring), with: .color(Skin.traceStrong))
            context.fill(Path(ellipseIn: ring.insetBy(dx: 4 * u, dy: 4 * u)), with: .color(Skin.tunnel))
        }

        for index in 0..<3 { coil(left + (92 + CGFloat(index) * 27) * u, 20 * u) }
        for index in 0..<6 { capacitor(left + (180 + CGFloat(index) * 10) * u, 24 * u) }
        for index in 0..<7 { capacitor(left + (92 + CGFloat(index) * 10) * u, bottom - 34 * u) }
        controller(left + 178 * u, bottom - 52 * u)
        for index in 0..<4 { capacitor(left + 10 * u, bottom / 2 + (CGFloat(index) * 11 - 20) * u, upright: false) }
        screw(right - 16 * u, 25 * u)
        screw(right - 16 * u, bottom - 25 * u)
        screw(left + 64 * u, bottom - 25 * u)
        screw(left + 16 * u, 83 * u)
    }
}

/// Everything standing above the air: fins, memory and the spare battery cells.
struct HardwareView: View, Equatable {
    let layout: BoardLayout
    let batteryCelsius: Double

    var body: some View {
        Canvas { context, _ in
            let u = layout.unit
            for fin in layout.fins {
                context.fill(Path(fin.offsetBy(dx: 0, dy: 2.2 * u)), with: .color(.black.opacity(0.35)))
                context.fill(Path(roundedRect: fin, cornerRadius: 1), with: .color(Skin.fin))
            }
            for module in layout.memory {
                let shape = Path(roundedRect: module, cornerRadius: 3 * u)
                PartArt.block(module, corner: 3 * u, height: 5 * u, side: Skin.package, in: &context)
                context.fill(shape, with: .color(Skin.package))
                context.stroke(Path(roundedRect: module.insetBy(dx: 4 * u, dy: 4 * u), cornerRadius: 1.5 * u), with: .color(.white.opacity(0.2)), lineWidth: 1)
                context.fill(
                    Path(ellipseIn: CGRect(x: module.minX + 8 * u, y: module.minY + 8 * u, width: 3.5 * u, height: 3.5 * u)),
                    with: .color(.white.opacity(0.4))
                )
            }
            for cell in layout.spareCells {
                PartArt.cell(cell, corner: layout.corner("battery"), unit: u, celsius: batteryCelsius, in: &context)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Drawings of the parts that carry a reading.
enum PartArt {
    /// Gives a part height: a stepped shadow on the board, then a side wall under its face. Seen slightly from the front.
    static func block(_ frame: CGRect, corner: CGFloat, height: CGFloat, side: Color, in context: inout GraphicsContext) {
        for step in 1...4 {
            // Steps instead of a blur, which would be worked out again whenever a reading changes.
            let grow = CGFloat(step) * height * 0.16
            let shadow = frame.offsetBy(dx: 0, dy: height * 1.35).insetBy(dx: -grow * 0.6, dy: -grow * 0.6)
            context.fill(Path(roundedRect: shadow, cornerRadius: corner + grow), with: .color(.black.opacity(0.10)))
        }
        let wall = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height + height)
        context.fill(Path(roundedRect: wall, cornerRadius: corner), with: .color(side))
        context.fill(Path(roundedRect: wall, cornerRadius: corner), with: .color(.black.opacity(0.42)))
    }

    /// A soft battery pouch: folded side seams and a flat face.
    static func cell(_ frame: CGRect, corner: CGFloat, unit u: CGFloat, celsius: Double, in context: inout GraphicsContext) {
        let shape = Path(roundedRect: frame, cornerRadius: corner)
        block(frame, corner: corner, height: 9 * u, side: Heat.color(celsius), in: &context)
        context.fill(shape, with: .color(Heat.color(celsius)))
        context.fill(shape, with: .color(.black.opacity(0.16)))
        let face = Path(roundedRect: frame.insetBy(dx: 9 * u, dy: 4 * u), cornerRadius: corner * 0.6)
        context.fill(face, with: .color(Heat.color(celsius)))
        context.stroke(face, with: .color(.white.opacity(0.28)), lineWidth: 1)
    }

    /// Two rows of cores. No row gets more than can still be told apart.
    static func split(_ cores: [Int], otherwise: (Int, Int)) -> (Int, Int) {
        let most = 24
        guard let first = cores.first else { return otherwise }
        if cores.count > 1 { return (min(most, first), min(most, cores.dropFirst().reduce(0, +))) }
        return (min(most, (first + 1) / 2), min(most, first / 2))
    }

    /// A chip package with solder pads round the rim and a die showing its blocks.
    static func chip(_ id: String, _ frame: CGRect, corner: CGFloat, unit u: CGFloat, celsius: Double, in context: inout GraphicsContext) {
        let shape = Path(roundedRect: frame, cornerRadius: corner)
        block(frame, corner: corner, height: 7 * u, side: Skin.package, in: &context)
        context.fill(shape, with: .color(Skin.package))
        context.stroke(Path(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), cornerRadius: corner), with: .color(.white.opacity(0.22)), lineWidth: 1)

        var pads = Path()
        let across = Int((frame.width / u - 16) / 6), down = Int((frame.height / u - 16) / 6)
        for index in 0..<across {
            let x = frame.midX + (CGFloat(index) - CGFloat(across - 1) / 2) * 6 * u - 1.5 * u
            pads.addRect(CGRect(x: x, y: frame.minY + 3 * u, width: 3 * u, height: 3 * u))
            pads.addRect(CGRect(x: x, y: frame.maxY - 6 * u, width: 3 * u, height: 3 * u))
        }
        for index in 0..<down {
            let y = frame.midY + (CGFloat(index) - CGFloat(down - 1) / 2) * 6 * u - 1.5 * u
            pads.addRect(CGRect(x: frame.minX + 3 * u, y: y, width: 3 * u, height: 3 * u))
            pads.addRect(CGRect(x: frame.maxX - 6 * u, y: y, width: 3 * u, height: 3 * u))
        }
        context.fill(pads, with: .color(.white.opacity(0.3)))

        let die = frame.insetBy(dx: 10 * u, dy: 10 * u)
        context.fill(Path(roundedRect: die, cornerRadius: 2 * u), with: .color(Heat.color(celsius)))

        // Blocks sit along the top and bottom of the die, leaving the middle clear for the reading.
        let ink = Heat.ink(on: celsius)
        func row(_ count: Int, top: CGFloat, height: CGFloat) {
            guard count > 0 else { return }
            // Large chips have many cores, so the gaps narrow with them.
            let gap = min(2.5 * u, die.width / CGFloat(count) * 0.22)
            let inner = die.insetBy(dx: 4 * u, dy: 4 * u)
            let width = (inner.width - gap * CGFloat(count - 1)) / CGFloat(count)
            for index in 0..<count {
                let block = CGRect(x: inner.minX + CGFloat(index) * (width + gap), y: top, width: width, height: height)
                context.fill(Path(roundedRect: block, cornerRadius: 1.2 * u), with: .color(ink.opacity(0.13)))
                context.stroke(Path(roundedRect: block, cornerRadius: 1.2 * u), with: .color(ink.opacity(0.32)), lineWidth: 0.8)
            }
        }
        switch id {
        case "cpu":
            // Faster cores above, the others below.
            let cores = split(ChipInfo.current.cpuCores, otherwise: (4, 6))
            row(cores.0, top: die.minY + 4 * u, height: 15 * u)
            row(cores.1, top: die.maxY - 14 * u, height: 10 * u)
        case "gpu":
            let cores = split(ChipInfo.current.gpuCores.map { [$0] } ?? [], otherwise: (8, 8))
            row(cores.0, top: die.minY + 4 * u, height: 8 * u)
            row(cores.1, top: die.maxY - 12 * u, height: 8 * u)
        default:
            row(2, top: die.minY + 4 * u, height: 8 * u)
            row(5, top: die.maxY - 11 * u, height: 7 * u)
        }
    }
}
