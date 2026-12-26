// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import VaneCore

/// One moment on a ribbon.
struct RibbonPoint: Equatable {
    let date: Date
    let celsius: Double
    let rpm: Double
    var app: String?
}

/// Time as one ribbon of air: thicker when the fan ran faster, coloured by the hottest temperature.
struct HistoryRibbon: View {
    let points: [RibbonPoint]
    /// The right edge.
    let end: Date
    let window: TimeInterval
    /// A longer silence than this, such as sleep, leaves a gap.
    let longestGap: TimeInterval
    let maxRPM: Double
    let startLabel: String
    let accessibilityLabel: String
    @Binding var inspected: RibbonPoint?

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                Canvas { context, size in
                    draw(in: &context, size: size)
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let place):
                        let date = end.addingTimeInterval(-window * (1 - Double(max(0, min(1, place.x / geo.size.width)))))
                        let nearest = points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
                        inspected = nearest.flatMap { abs($0.date.timeIntervalSince(date)) <= longestGap ? $0 : nil }
                    case .ended:
                        inspected = nil
                    }
                }
            }
            HStack {
                Text(startLabel)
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
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(summary)
    }

    private var summary: String {
        guard let first = points.first, let last = points.last else { return "No readings yet" }
        let trend = last.celsius > first.celsius + 3 ? "Getting hotter" : last.celsius < first.celsius - 3 ? "Cooling" : "Steady"
        return "\(trend), fan at \(rpmText(last.rpm)) rpm"
    }

    /// Stretches without a gap.
    private var stretches: [ArraySlice<RibbonPoint>] {
        var result: [ArraySlice<RibbonPoint>] = []
        var start = points.startIndex
        for index in points.indices.dropFirst() where points[index].date.timeIntervalSince(points[index - 1].date) > longestGap {
            result.append(points[start..<index])
            start = index
        }
        if start < points.endIndex { result.append(points[start...]) }
        return result
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let middle = size.height / 2
        func x(_ date: Date) -> CGFloat {
            size.width * CGFloat(1 - end.timeIntervalSince(date) / window)
        }

        // Moments without a reading.
        func dots(from start: CGFloat, to stop: CGFloat) {
            guard stop - start > 6 else { return }
            var line = Path()
            line.move(to: CGPoint(x: start, y: middle))
            line.addLine(to: CGPoint(x: stop, y: middle))
            context.stroke(line, with: .color(Skin.line), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [1, 6]))
        }
        var edge: CGFloat = 0
        for stretch in stretches {
            dots(from: edge == 0 ? 0 : edge + 6, to: x(stretch.first!.date) - 6)
            fill(stretch, in: &context, size: size, x: x)
            edge = max(1, x(stretch.last!.date))
        }
        dots(from: edge == 0 ? 0 : edge + 6, to: size.width)

        if let inspected {
            context.fill(
                Path(CGRect(x: max(0, x(inspected.date) - 0.75), y: 0, width: 1.5, height: size.height)),
                with: .color(Skin.ink)
            )
        }
    }

    /// One smooth outline, filled with the temperature at each moment.
    private func fill(_ stretch: ArraySlice<RibbonPoint>, in context: inout GraphicsContext, size: CGSize, x: (Date) -> CGFloat) {
        let samples = Array(stretch)
        guard samples.count > 1 else { return }
        let middle = size.height / 2
        let edges = samples.map { point in
            CGPoint(x: x(point.date), y: (4 + (size.height - 8) * CGFloat(max(0, min(1, point.rpm / max(1, maxRPM))))) / 2)
        }
        var outline = Path()
        outline.addLines(edges.map { CGPoint(x: $0.x, y: middle - $0.y) } + edges.reversed().map { CGPoint(x: $0.x, y: middle + $0.y) })
        outline.closeSubpath()
        let stops = edges.indices.map { index in
            Gradient.Stop(color: Heat.color(samples[index].celsius), location: max(0, min(1, edges[index].x / max(1, size.width))))
        }
        context.drawLayer { layer in
            layer.clip(to: Path(CGRect(origin: .zero, size: size)))
            layer.fill(outline, with: .linearGradient(Gradient(stops: stops), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))
        }
    }
}

extension HistoryRibbon {
    /// The last 90 seconds, from every reading.
    static func recent(_ samples: [TelemetrySample], maxRPM: Double, inspected: Binding<RibbonPoint?>) -> HistoryRibbon {
        let end = samples.last?.timestamp ?? .now
        // Keep one reading from just before the window, or its first moments have nothing to blend from.
        let first = samples.lastIndex { end.timeIntervalSince($0.timestamp) >= 90 } ?? samples.startIndex
        return HistoryRibbon(
            points: samples[first...].map { RibbonPoint(date: $0.timestamp, celsius: $0.maxTemp, rpm: $0.averageRPM) },
            end: end,
            window: 90,
            longestGap: 20,
            maxRPM: maxRPM,
            startLabel: "90 s ago",
            accessibilityLabel: "Temperature and fan speed over the last 90 seconds",
            inspected: inspected
        )
    }

    /// The last 24 hours, in steps of five minutes.
    static func day(_ minutes: [DayMinute], maxRPM: Double, inspected: Binding<RibbonPoint?>) -> HistoryRibbon {
        let step = 300.0
        var points: [RibbonPoint] = []
        var group: ArraySlice<DayMinute> = []
        func close() {
            guard let last = group.last else { return }
            let apps = Dictionary(grouping: group.compactMap(\.app), by: { $0 }).max { $0.value.count < $1.value.count }?.key
            points.append(RibbonPoint(
                date: last.date,
                celsius: group.map(\.maxTemp).max() ?? 0,
                rpm: group.map(\.averageRPM).reduce(0, +) / Double(group.count),
                app: apps
            ))
        }
        for index in minutes.indices {
            let slot = (minutes[index].date.timeIntervalSinceReferenceDate / step).rounded(.down)
            if let last = group.last, (last.date.timeIntervalSinceReferenceDate / step).rounded(.down) != slot {
                close()
                group = minutes[index...index]
            } else {
                group = minutes[(group.isEmpty ? index : group.startIndex)...index]
            }
        }
        close()
        return HistoryRibbon(
            points: points,
            end: minutes.last?.date ?? .now,
            window: 24 * 3600,
            longestGap: 660,
            maxRPM: maxRPM,
            startLabel: "24 hours ago",
            accessibilityLabel: "Temperature and fan speed over the last 24 hours",
            inspected: inspected
        )
    }
}
