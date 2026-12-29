// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import VaneCore

/// The fan curve: temperature across, fan speed up. Drag its points.
struct CurveEditorView: View {
    let points: [CurvePoint]
    /// Nil when there is no reading to mark.
    let currentTemperature: Double?
    /// Where the Mac has just been. Empty when it does not match the temperature the curve follows.
    let trail: [TelemetrySample]
    let unit: TemperatureUnit
    let onUpdate: (Int, Double, Double) -> Void

    @State private var activeID: Int?
    @State private var hoverID: Int?
    @GestureState private var isDragging = false

    private let low = 30.0
    private let high = 100.0
    /// Room for the labels on the left and below, and for a whole point at the other edges.
    private let edges = EdgeInsets(top: 14, leading: 48, bottom: 28, trailing: 14)

    private var sorted: [CurvePoint] { points.sorted { $0.temperature < $1.temperature } }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Canvas { context, size in draw(in: &context, size: size) }
                    .accessibilityHidden(true)
                ForEach(sorted) { point in handle(point, in: geo.size) }
            }
            .coordinateSpace(name: "curve")
            .onChange(of: isDragging) { _, dragging in
                // Also runs when a drag is interrupted, which never reaches `onEnded`.
                if !dragging { activeID = nil }
            }
        }
    }

    private func handle(_ point: CurvePoint, in size: CGSize) -> some View {
        let active = activeID == point.id
        let center = CGPoint(x: x(point.temperature, size), y: y(point.fanFraction, size))
        let percent = Int((point.fanFraction * 100).rounded())
        let width: CGFloat = active || hoverID == point.id ? 22 : 18
        return Circle()
            .fill(Skin.surface)
            .overlay(Circle().strokeBorder(Skin.ink, lineWidth: 3))
            .frame(width: width, height: width)
            .frame(width: 34, height: 34)
            .contentShape(Circle())
            .overlay {
                if active {
                    Text("\(percent)% at \(unit.format(point.temperature, decimals: 0))")
                        .font(.vane(13, .bold))
                        .monospacedDigit()
                        .foregroundStyle(Skin.surface)
                        .fixedSize()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Skin.ink, in: RoundedRectangle(cornerRadius: 6))
                        .offset(x: center.x > size.width * 0.8 ? -74 : 74)
                }
            }
            .onHover { hoverID = $0 ? point.id : nil }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("curve"))
                    .updating($isDragging) { _, state, _ in state = true }
                    .onChanged { value in
                        activeID = point.id
                        onUpdate(point.id, temperature(value.location.x, size), fraction(value.location.y, size))
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("Curve point at \(unit.format(point.temperature, decimals: 0))")
            .accessibilityValue("\(percent) percent")
            .accessibilityAdjustableAction { direction in
                onUpdate(point.id, point.temperature, point.fanFraction + (direction == .increment ? 0.05 : -0.05))
            }
            // Positioned last, so each point only responds within its own circle.
            .position(center)
            .zIndex(active ? 1 : 0)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let left = edges.leading, right = size.width - edges.trailing
        let floor = y(0, size)

        for level in [0.0, 0.25, 0.5, 0.75, 1.0] {
            var line = Path()
            line.move(to: CGPoint(x: left, y: y(level, size)))
            line.addLine(to: CGPoint(x: right, y: y(level, size)))
            context.stroke(line, with: .color(Skin.line.opacity(level == 0 ? 1 : 0.6)), lineWidth: 1)
            context.draw(
                Text("\(Int(level * 100))%").font(.vane(12)).foregroundStyle(Skin.inkSecondary),
                at: CGPoint(x: left - 10, y: y(level, size)),
                anchor: .trailing
            )
        }
        for celsius in stride(from: 40.0, through: 100, by: 10) {
            context.draw(
                Text(unit.format(celsius, decimals: 0)).font(.vane(12)).foregroundStyle(Skin.inkSecondary),
                at: CGPoint(x: x(celsius, size), y: size.height - 8),
                anchor: celsius == 100 ? .trailing : .center
            )
        }

        guard let first = sorted.first, let last = sorted.last else { return }
        var curve = Path()
        curve.move(to: CGPoint(x: left, y: y(first.fanFraction, size)))
        for point in sorted { curve.addLine(to: CGPoint(x: x(point.temperature, size), y: y(point.fanFraction, size))) }
        curve.addLine(to: CGPoint(x: right, y: y(last.fanFraction, size)))
        var area = curve
        area.addLine(to: CGPoint(x: right, y: floor))
        area.addLine(to: CGPoint(x: left, y: floor))
        area.closeSubpath()

        let heat = GraphicsContext.Shading.linearGradient(
            Heat.gradient(from: low, to: high),
            startPoint: CGPoint(x: left, y: 0),
            endPoint: CGPoint(x: right, y: 0)
        )
        context.drawLayer { layer in
            layer.opacity = 0.42
            layer.fill(area, with: heat)
        }
        context.stroke(curve, with: .color(Skin.ink), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))

        if trail.count > 1 {
            var path = Path()
            path.addLines(trail.suffix(60).map { CGPoint(x: x($0.maxTemp, size), y: y($0.averageFraction, size)) })
            context.stroke(path, with: .color(Skin.ink.opacity(0.55)), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: [0.5, 5]))
        }

        // Where the Mac is on the curve right now.
        guard let currentTemperature else { return }
        let nowX = x(currentTemperature, size)
        let nowY = y(ThermalCurve.evaluate(temperature: currentTemperature, points: points), size)
        var line = Path()
        line.move(to: CGPoint(x: nowX, y: edges.top))
        line.addLine(to: CGPoint(x: nowX, y: floor))
        context.stroke(line, with: .color(Skin.ink), lineWidth: 1.2)
        context.fill(Path(ellipseIn: CGRect(x: nowX - 5, y: nowY - 5, width: 10, height: 10)), with: .color(Skin.ink))
        let nearEdge = nowX > right - 70
        context.draw(
            Text("Now, \(unit.format(currentTemperature, decimals: 0))").font(.vane(13, .bold)).foregroundStyle(Skin.ink),
            at: CGPoint(x: nowX + (nearEdge ? -7 : 7), y: edges.top + 8),
            anchor: nearEdge ? .trailing : .leading
        )
    }

    private func x(_ celsius: Double, _ size: CGSize) -> CGFloat {
        edges.leading + CGFloat(max(0, min(1, (celsius - low) / (high - low)))) * (size.width - edges.leading - edges.trailing)
    }

    private func y(_ fraction: Double, _ size: CGSize) -> CGFloat {
        size.height - edges.bottom - CGFloat(max(0, min(1, fraction))) * (size.height - edges.top - edges.bottom)
    }

    private func temperature(_ x: CGFloat, _ size: CGSize) -> Double {
        low + max(0, min(1, Double((x - edges.leading) / (size.width - edges.leading - edges.trailing)))) * (high - low)
    }

    private func fraction(_ y: CGFloat, _ size: CGSize) -> Double {
        max(0, min(1, Double((size.height - edges.bottom - y) / (size.height - edges.top - edges.bottom))))
    }
}
