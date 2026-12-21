// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import Foundation

/// Piecewise-linear temperature-to-fan-speed curve evaluator.
public enum ThermalCurve {
    public static let defaultPoints: [CurvePoint] = [
        CurvePoint(id: 0, temperature: 40, fanFraction: 0.05),
        CurvePoint(id: 1, temperature: 60, fanFraction: 0.30),
        CurvePoint(id: 2, temperature: 78, fanFraction: 0.68),
        CurvePoint(id: 3, temperature: 92, fanFraction: 1.00)
    ]

    public static let silentPoints: [CurvePoint] = [
        CurvePoint(id: 0, temperature: 45, fanFraction: 0.0),
        CurvePoint(id: 1, temperature: 68, fanFraction: 0.20),
        CurvePoint(id: 2, temperature: 82, fanFraction: 0.55),
        CurvePoint(id: 3, temperature: 95, fanFraction: 1.0)
    ]

    /// Evaluates the fan fraction [0, 1] for a given temperature using linear interpolation.
    public static func evaluate(temperature: Double, points: [CurvePoint]) -> Double {
        let sorted = points.sorted { $0.temperature < $1.temperature }
        guard let first = sorted.first, let last = sorted.last else { return 0 }

        if temperature <= first.temperature {
            return clamp(first.fanFraction)
        }
        if temperature >= last.temperature {
            return clamp(last.fanFraction)
        }

        for index in 0..<(sorted.count - 1) {
            let low = sorted[index]
            let high = sorted[index + 1]
            if temperature >= low.temperature && temperature <= high.temperature {
                let span = high.temperature - low.temperature
                guard span > 0 else { return clamp(high.fanFraction) }
                let t = (temperature - low.temperature) / span
                return clamp(low.fanFraction + t * (high.fanFraction - low.fanFraction))
            }
        }
        return clamp(last.fanFraction)
    }

    /// Moves one point without letting it pass its neighbours, so the fan never slows down as the Mac heats up.
    public static func moving(
        _ id: Int,
        toTemperature temperature: Double,
        fanFraction: Double,
        in points: [CurvePoint]
    ) -> [CurvePoint] {
        var sorted = points.sorted { $0.temperature < $1.temperature }
        guard let index = sorted.firstIndex(where: { $0.id == id }) else { return points }
        let before = index > 0 ? sorted[index - 1] : nil
        let after = index < sorted.count - 1 ? sorted[index + 1] : nil

        let coolest = before.map { $0.temperature + 2 } ?? 30
        let hottest = after.map { $0.temperature - 2 } ?? 100
        let slowest = before?.fanFraction ?? 0
        let fastest = after?.fanFraction ?? 1
        sorted[index] = CurvePoint(
            id: id,
            temperature: max(coolest, min(max(coolest, hottest), temperature)),
            fanFraction: max(slowest, min(max(slowest, fastest), fanFraction))
        )
        return sorted
    }

    private static func clamp(_ value: Double) -> Double {
        max(0, min(1, value))
    }
}
