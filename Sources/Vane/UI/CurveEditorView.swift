// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import VaneCore

/// Temperature-to-speed curve. Drag a point to change how hard the fan works at that temperature.
struct CurveEditorView: View {
    let points: [CurvePoint]
    let currentTemperature: Double
    let unit: TemperatureUnit
    let deck: DeckMetrics
    let onUpdate: (Int, Double, Double) -> Void

    @State private var activeID: Int?
    @State private var hoverID: Int?

    private let low = 30.0
    private let high = 100.0
    private var gutter: CGFloat { deck.gutter }
    private let top: CGFloat = 16
    private let bottom: CGFloat = 10
    private let pitch: CGFloat = 7

    private var sorted: [CurvePoint] { points.sorted { $0.temperature < $1.temperature } }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    Canvas { context, size in
                        draw(in: &context, size: size)
                    }
                    ForEach(sorted) { point in
                        handle(point, in: geo.size)
                    }
                }
                .coordinateSpace(name: "curve")
            }
            .frame(height: deck.well)
            .background(Recess())

            Canvas { context, size in
                for celsius in [40.0, 60.0, 80.0, 100.0] {
                    context.draw(
                        Text(unit.format(celsius, decimals: 0))
                            .font(.system(size: 12)).monospacedDigit().foregroundStyle(Skin.inkSecondary),
                        at: CGPoint(x: x(celsius, size), y: size.height / 2),
                        anchor: celsius == 100 ? .trailing : .center
                    )
                }
            }
            .frame(height: deck.footer)
            .accessibilityHidden(true)
        }
    }

    private func handle(_ point: CurvePoint, in size: CGSize) -> some View {
        let active = activeID == point.id
        let center = CGPoint(x: x(point.temperature, size), y: y(point.fanFraction, size))
        let percent = Int((point.fanFraction * 100).rounded())
        return Circle()
            .fill(LinearGradient(colors: [Color(white: 0.98), Color(white: 0.66)], startPoint: .top, endPoint: .bottom))
            .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.7), radius: 3, y: 2)
            .frame(width: active || hoverID == point.id ? 18 : 14, height: active || hoverID == point.id ? 18 : 14)
            .frame(width: 28, height: 28)
            .contentShape(Circle())
            .overlay {
                if active {
                    Text("\(percent)% at \(unit.format(point.temperature, decimals: 0))")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.black)
                        .fixedSize()
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Recess.ink, in: RoundedRectangle(cornerRadius: 4))
                        .offset(
                            x: center.x > (size.width - gutter) * 0.8 ? -52 : (center.x < 50 ? 52 : 0),
                            y: center.y < 40 ? 26 : -26
                        )
                }
            }
            .onHover { hoverID = $0 ? point.id : nil }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("curve"))
                    .onChanged { value in
                        activeID = point.id
                        onUpdate(point.id, temperature(value.location.x, size), fraction(value.location.y, size))
                    }
                    .onEnded { _ in activeID = nil }
            )
            .accessibilityElement()
            .accessibilityLabel("Curve point at \(unit.format(point.temperature, decimals: 0))")
            .accessibilityValue("\(percent) percent")
            .accessibilityAdjustableAction { direction in
                onUpdate(point.id, point.temperature, point.fanFraction + (direction == .increment ? 0.05 : -0.05))
            }
            // Positioned after the gesture so each point only responds within its own circle.
            .position(center)
            .zIndex(active ? 1 : 0)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let right = size.width - gutter
        let floor = size.height - bottom

        // One lit slot per step of temperature; its height is the speed the fan will run there.
        let count = Int(right / pitch)
        let origin = right - CGFloat(count) * pitch
        for index in 0..<count {
            let slot = origin + CGFloat(index) * pitch
            let celsius = temperature(slot + pitch / 2, size)
            let speed = ThermalCurve.evaluate(temperature: celsius, points: points)
            context.drawLight(
                x: slot,
                width: pitch - 1.5,
                level: min(floor - 2, y(speed, size)),
                floor: floor,
                celsius: celsius,
                strength: 0.80
            )
            context.drawFin(x: slot + pitch - 1.5, width: 1.5, top: 8, floor: floor)
        }

        var curve = Path()
        if let first = sorted.first, let last = sorted.last {
            curve.move(to: CGPoint(x: 0, y: y(first.fanFraction, size)))
            for point in sorted {
                curve.addLine(to: CGPoint(x: x(point.temperature, size), y: y(point.fanFraction, size)))
            }
            curve.addLine(to: CGPoint(x: right, y: y(last.fanFraction, size)))
        }
        context.stroke(
            curve,
            with: .color(.white.opacity(0.85)),
            style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
        )

        func note(_ text: String, _ point: CGPoint, _ anchor: UnitPoint, _ color: Color = Recess.inkSecondary) {
            context.draw(
                Text(text).font(.system(size: 11)).monospacedDigit().foregroundStyle(color),
                at: point,
                anchor: anchor
            )
        }
        for (level, label) in [(0.0, "0%"), (0.5, "50%"), (1.0, "100%")] {
            let offset: CGFloat = level == 0 ? -5 : 0
            note(label, CGPoint(x: size.width - deck.margin, y: y(level, size) + offset), .trailing)
        }

        // Where the Mac is on the curve right now.
        let nowX = x(currentTemperature, size)
        let nowY = y(ThermalCurve.evaluate(temperature: currentTemperature, points: points), size)
        context.fill(Path(CGRect(x: nowX - 0.5, y: 8, width: 1, height: floor - 8)), with: .color(.white.opacity(0.75)))
        context.fill(Path(ellipseIn: CGRect(x: nowX - 3, y: nowY - 3, width: 6, height: 6)), with: .color(.white))
        let nearEdge = nowX > right - 40
        note("now", CGPoint(x: nowX + (nearEdge ? -5 : 5), y: 15), nearEdge ? .trailing : .leading, Recess.ink)
    }

    private func x(_ celsius: Double, _ size: CGSize) -> CGFloat {
        CGFloat(max(0, min(1, (celsius - low) / (high - low)))) * (size.width - gutter)
    }

    private func y(_ fraction: Double, _ size: CGSize) -> CGFloat {
        size.height - bottom - CGFloat(max(0, min(1, fraction))) * (size.height - top - bottom)
    }

    private func temperature(_ x: CGFloat, _ size: CGSize) -> Double {
        low + max(0, min(1, Double(x / (size.width - gutter)))) * (high - low)
    }

    private func fraction(_ y: CGFloat, _ size: CGSize) -> Double {
        max(0, min(1, Double((size.height - bottom - y) / (size.height - top - bottom))))
    }
}
