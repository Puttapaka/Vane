// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import VaneCore

/// The fan curve as a stream that widens with heat. Its height at each temperature is the speed the fan will run.
struct CurveEditorView: View {
    let points: [CurvePoint]
    /// Nil when there is no reading to mark.
    let currentTemperature: Double?
    let unit: TemperatureUnit
    let onUpdate: (Int, Double, Double) -> Void

    @State private var activeID: Int?
    @State private var hoverID: Int?
    @GestureState private var isDragging = false

    private let low = 30.0
    private let high = 100.0
    private let gutter: CGFloat = 44
    private let inset: CGFloat = 8

    private var sorted: [CurvePoint] { points.sorted { $0.temperature < $1.temperature } }

    var body: some View {
        VStack(spacing: 4) {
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
                .onChange(of: isDragging) { _, dragging in
                    // Also runs when a drag is interrupted, which never reaches `onEnded`.
                    if !dragging { activeID = nil }
                }
            }
            Canvas { context, size in
                for celsius in [40.0, 60.0, 80.0, 100.0] {
                    context.draw(
                        Text(unit.format(celsius, decimals: 0)).font(.vane(12)).foregroundStyle(Skin.inkSecondary),
                        at: CGPoint(x: x(celsius, size), y: size.height / 2),
                        anchor: celsius == 100 ? .trailing : .center
                    )
                }
            }
            .frame(height: 16)
            .accessibilityHidden(true)
        }
    }

    private func handle(_ point: CurvePoint, in size: CGSize) -> some View {
        let active = activeID == point.id
        let center = CGPoint(x: x(point.temperature, size), y: y(point.fanFraction, size))
        let percent = Int((point.fanFraction * 100).rounded())
        return Circle()
            .fill(Skin.tunnel)
            .overlay(Circle().strokeBorder(Skin.ink, lineWidth: 2.5))
            .frame(width: active || hoverID == point.id ? 18 : 14, height: active || hoverID == point.id ? 18 : 14)
            .frame(width: 28, height: 28)
            .contentShape(Circle())
            .overlay {
                if active {
                    Text("\(percent)% at \(unit.format(point.temperature, decimals: 0))")
                        .font(.vane(12, .bold))
                        .monospacedDigit()
                        .foregroundStyle(Skin.onFrame)
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Skin.frame, in: RoundedRectangle(cornerRadius: 4))
                        .offset(x: center.x > (size.width - gutter) * 0.8 ? -64 : 64)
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
        let right = size.width - gutter
        let floor = size.height - inset

        func outline(scale: Double) -> Path {
            var path = Path()
            guard let first = sorted.first, let last = sorted.last else { return path }
            path.move(to: CGPoint(x: 0, y: y(first.fanFraction * scale, size)))
            for point in sorted {
                path.addLine(to: CGPoint(x: x(point.temperature, size), y: y(point.fanFraction * scale, size)))
            }
            path.addLine(to: CGPoint(x: right, y: y(last.fanFraction * scale, size)))
            return path
        }

        let heat = GraphicsContext.Shading.linearGradient(
            Heat.gradient(from: low, to: high),
            startPoint: .zero,
            endPoint: CGPoint(x: right, y: 0)
        )
        // Air lines fanning out from the floor to the curve.
        for line in 0...7 {
            let isEdge = line == 7
            context.stroke(
                outline(scale: Double(line) / 7),
                with: heat,
                style: StrokeStyle(lineWidth: isEdge ? 3 : 1.5, lineCap: .round, lineJoin: .round)
            )
        }

        for (level, label) in [(0.0, "0%"), (0.5, "50%"), (1.0, "100%")] {
            context.draw(
                Text(label).font(.vane(12)).foregroundStyle(Skin.inkSecondary),
                at: CGPoint(x: size.width, y: y(level, size)),
                anchor: .trailing
            )
        }

        // Where the Mac is on the curve right now.
        guard let currentTemperature else { return }
        let nowX = x(currentTemperature, size)
        let nowY = y(ThermalCurve.evaluate(temperature: currentTemperature, points: points), size)
        context.fill(Path(CGRect(x: nowX - 0.75, y: 0, width: 1.5, height: floor)), with: .color(Skin.ink))
        context.fill(Path(ellipseIn: CGRect(x: nowX - 4, y: nowY - 4, width: 8, height: 8)), with: .color(Skin.ink))
        let nearEdge = nowX > right - 40
        context.draw(
            Text("now").font(.vane(12, .semibold)).foregroundStyle(Skin.ink),
            at: CGPoint(x: nowX + (nearEdge ? -6 : 6), y: 7),
            anchor: nearEdge ? .trailing : .leading
        )
    }

    private func x(_ celsius: Double, _ size: CGSize) -> CGFloat {
        CGFloat(max(0, min(1, (celsius - low) / (high - low)))) * (size.width - gutter)
    }

    private func y(_ fraction: Double, _ size: CGSize) -> CGFloat {
        size.height - inset - CGFloat(max(0, min(1, fraction))) * (size.height - inset * 2)
    }

    private func temperature(_ x: CGFloat, _ size: CGSize) -> Double {
        low + max(0, min(1, Double(x / (size.width - gutter)))) * (high - low)
    }

    private func fraction(_ y: CGFloat, _ size: CGSize) -> Double {
        max(0, min(1, Double((size.height - inset - y) / (size.height - inset * 2))))
    }
}
