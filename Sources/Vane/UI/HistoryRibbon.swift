// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import VaneCore

/// The last 90 seconds as one ribbon of air: thicker when the fan ran faster, coloured by the hottest temperature.
struct HistoryRibbon: View {
    let samples: [TelemetrySample]
    let maxRPM: Double
    @Binding var inspected: TelemetrySample?

    static let window: TimeInterval = 90

    private var latest: Date { samples.last?.timestamp ?? .now }
    private var visible: [TelemetrySample] {
        // Keep one reading from just before the window, or its first moments have nothing to blend from.
        let start = latest.addingTimeInterval(-Self.window)
        let first = samples.lastIndex { $0.timestamp <= start } ?? samples.startIndex
        return Array(samples[first...])
    }

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                Canvas { context, size in
                    draw(in: &context, size: size)
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point):
                        let age = Self.window * (1 - Double(max(0, min(1, point.x / geo.size.width))))
                        inspected = visible.min {
                            abs(latest.timeIntervalSince($0.timestamp) - age) < abs(latest.timeIntervalSince($1.timestamp) - age)
                        }
                    case .ended:
                        inspected = nil
                    }
                }
            }
            HStack {
                Text("90 s ago")
                Spacer()
                Text("Thicker is faster, warmer colour is hotter")
                Spacer()
                Text("now")
            }
            .font(.vane(12))
            .foregroundStyle(Skin.inkSecondary)
        }
        .onDisappear { inspected = nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Temperature and fan speed over the last 90 seconds")
        .accessibilityValue(summary)
    }

    private var summary: String {
        guard let first = visible.first, let last = visible.last else { return "No readings yet" }
        let trend = last.maxTemp > first.maxTemp + 3 ? "Getting hotter" : last.maxTemp < first.maxTemp - 3 ? "Cooling" : "Steady"
        return "\(trend), fan at \(rpmText(last.averageRPM)) rpm"
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let samples = visible
        let middle = size.height / 2
        func x(_ date: Date) -> CGFloat {
            size.width * CGFloat(1 - latest.timeIntervalSince(date) / Self.window)
        }

        // Moments without a reading yet.
        let start = max(0, samples.first.map { x($0.timestamp) } ?? size.width)
        if start > 6 {
            var line = Path()
            line.move(to: CGPoint(x: 0, y: middle))
            line.addLine(to: CGPoint(x: start - 6, y: middle))
            context.stroke(line, with: .color(Skin.line), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [1, 6]))
        }
        guard samples.count > 1 else { return }

        // One smooth outline, filled with the temperature at each moment.
        func edge(_ rpm: Double) -> CGFloat {
            (4 + (size.height - 8) * CGFloat(max(0, min(1, rpm / max(1, maxRPM))))) / 2
        }
        let points = samples.map { CGPoint(x: x($0.timestamp), y: edge($0.averageRPM)) }
        var outline = Path()
        for side in [-1, 1] as [CGFloat] {
            let ordered = side < 0 ? points : points.reversed()
            for (index, point) in ordered.enumerated() {
                let next = CGPoint(x: point.x, y: middle + side * point.y)
                if index == 0 {
                    if side < 0 { outline.move(to: next) } else { outline.addLine(to: next) }
                } else {
                    outline.addLine(to: next)
                }
            }
        }
        outline.closeSubpath()
        context.drawLayer { layer in
            layer.clip(to: Path(CGRect(origin: .zero, size: size)))
            layer.clip(to: outline)
            let stops = points.indices.map { index in
                Gradient.Stop(
                    color: Heat.color(samples[index].maxTemp),
                    location: max(0, min(1, points[index].x / max(1, size.width)))
                )
            }
            layer.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .linearGradient(Gradient(stops: stops), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
            )
        }

        if let inspected {
            context.fill(
                Path(CGRect(x: max(0, x(inspected.timestamp) - 0.75), y: 0, width: 1.5, height: size.height)),
                with: .color(Skin.ink)
            )
        }
    }
}
