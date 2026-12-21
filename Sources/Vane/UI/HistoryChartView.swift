// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import VaneCore

/// Row heights of the lower deck, shared so its two openings line up as one.
struct DeckMetrics {
    var header: CGFloat = 42
    var well: CGFloat = 128
    var footer: CGFloat = 36
    let gutter: CGFloat = 62
    let margin: CGFloat = 24
}

/// The last 90 seconds as a second, smaller vent. Each slot is a moment: light height and colour are the
/// hottest temperature, the metal bar below is fan speed. Slots stay shut until there is a reading for them.
struct HistoryChartView: View {
    let samples: [TelemetrySample]
    let unit: TemperatureUnit
    let maxRPM: Double
    let deck: DeckMetrics
    @Binding var inspected: TelemetrySample?

    static let window: TimeInterval = 90
    private let pitch: CGFloat = 7

    private var latest: Date { samples.last?.timestamp ?? .now }
    private var visible: [TelemetrySample] {
        samples.filter { latest.timeIntervalSince($0.timestamp) <= Self.window }
    }

    /// Rounded to tens and never tighter than 20°, so sensor noise does not look like a spike.
    private var range: (low: Double, high: Double) {
        let temps = visible.map(\.maxTemp)
        let low = (((temps.min() ?? 40) - 3) / 10).rounded(.down) * 10
        let high = (((temps.max() ?? 60) + 3) / 10).rounded(.up) * 10
        return (low, max(low + 20, high))
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                Canvas { context, size in
                    draw(in: &context, size: size)
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point):
                        let age = age(atX: point.x, width: geo.size.width)
                        inspected = visible.min {
                            abs(latest.timeIntervalSince($0.timestamp) - age) < abs(latest.timeIntervalSince($1.timestamp) - age)
                        }
                    case .ended:
                        inspected = nil
                    }
                }
            }
            .frame(height: deck.well)
            .background(Recess())

            HStack {
                Text("90 s ago")
                Spacer()
                Text("now")
            }
            .font(.system(size: 12))
            .foregroundStyle(Skin.inkSecondary)
            .padding(.trailing, deck.gutter)
            .padding(.leading, 12)
            .frame(height: deck.footer)
        }
        .onDisappear { inspected = nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Temperature and fan speed over the last 90 seconds")
        .accessibilityValue(summary)
    }

    private var summary: String {
        let temps = visible.map(\.maxTemp)
        guard let low = temps.min(), let high = temps.max() else { return "No readings yet" }
        return "Between \(unit.format(low, decimals: 0)) and \(unit.format(high, decimals: 0))"
    }

    private func age(atX x: CGFloat, width: CGFloat) -> TimeInterval {
        Self.window * (1 - Double(max(0, min(1, x / (width - deck.gutter)))))
    }

    /// The reading at a moment, blended between neighbouring samples. Nil before the first sample.
    private func reading(age: TimeInterval, in samples: [TelemetrySample]) -> (celsius: Double, rpm: Double)? {
        let time = latest.addingTimeInterval(-age)
        guard let upper = samples.firstIndex(where: { $0.timestamp >= time }) else { return nil }
        let after = samples[upper]
        guard upper > 0 else { return nil }
        let before = samples[upper - 1]
        let span = after.timestamp.timeIntervalSince(before.timestamp)
        let t = span > 0 ? time.timeIntervalSince(before.timestamp) / span : 1
        return (
            before.maxTemp + (after.maxTemp - before.maxTemp) * t,
            before.averageRPM + (after.averageRPM - before.averageRPM) * t
        )
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let right = size.width - deck.gutter
        let top: CGFloat = 14
        let floor = size.height * 0.70
        let fanTop = floor + 8
        let fanFloor = size.height - 8
        let (low, high) = range
        let samples = visible
        let count = Int(right / pitch)
        let origin = right - CGFloat(count) * pitch
        let marked = inspected.map { latest.timeIntervalSince($0.timestamp) }
        let markedIndex = marked.map { min(count - 1, max(0, Int((1 - $0 / Self.window) * Double(count)))) }

        for index in 0..<count {
            let x = origin + CGFloat(index) * pitch
            let age = Self.window * (1 - (Double(index) + 0.999) / Double(count))
            guard let reading = reading(age: age, in: samples) else {
                context.drawShutVane(x: x, width: pitch - 1, top: 8, floor: floor)
                context.drawShutVane(x: x, width: pitch - 1, top: fanTop, floor: fanFloor)
                continue
            }
            let strength = markedIndex == nil || markedIndex == index ? 1 : 0.45
            let level = floor - CGFloat(max(0.03, min(1, (reading.celsius - low) / (high - low)))) * (floor - top)
            context.drawLight(x: x, width: pitch - 1.5, level: level, floor: floor, celsius: reading.celsius, strength: strength)
            context.drawFin(x: x + pitch - 1.5, width: 1.5, top: 8, floor: floor)

            if reading.rpm > 0 {
                let height = max(2, CGFloat(min(1, reading.rpm / max(1, maxRPM))) * (fanFloor - fanTop))
                context.fill(
                    Path(CGRect(x: x, y: fanFloor - height, width: pitch - 1.5, height: height)),
                    with: .linearGradient(
                        Gradient(colors: [Color(white: 0.92), Color(white: 0.50)]),
                        startPoint: CGPoint(x: 0, y: fanFloor - height),
                        endPoint: CGPoint(x: 0, y: fanFloor)
                    )
                )
            }
        }
        // Metal bar between the two rows.
        context.fill(Path(CGRect(x: 0, y: floor, width: right, height: 1)), with: .color(Color(white: 0.42)))
        context.fill(Path(CGRect(x: 0, y: fanFloor, width: right, height: 1)), with: .color(Color(white: 0.30)))

        func note(_ text: String, _ y: CGFloat) {
            context.draw(
                Text(text).font(.system(size: 11)).monospacedDigit().foregroundStyle(Recess.inkSecondary),
                at: CGPoint(x: size.width - deck.margin, y: y),
                anchor: .trailing
            )
        }
        note(unit.format(high, decimals: 0), top + 2)
        note(unit.format(low, decimals: 0), floor - 5)
        note("Fan", (fanTop + fanFloor) / 2)
    }
}
