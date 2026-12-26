// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import Foundation

/// Runs the fan at three speeds and notes whether it gets there.
public struct FanCheck: Sendable, Equatable {
    public static let steps = [0.0, 0.5, 1.0]
    /// Longest wait for one speed.
    static let patience: TimeInterval = 15

    public internal(set) var step = 0
    var stepStarted: Date
    var steadyReadings = 0
    var readings: [FanCheckResult.Reading] = []

    public var fraction: Double { Self.steps[min(step, Self.steps.count - 1)] }

    /// Looks at the fans once. Returns the result after the last step.
    mutating func advance(fans: [FanState], now: Date) -> FanCheckResult? {
        let arrived = fans.allSatisfy { FanCheckResult.isClose($0.currentRPM, to: $0.targetRPM) }
        steadyReadings = arrived ? steadyReadings + 1 : 0
        guard steadyReadings >= 2 || now.timeIntervalSince(stepStarted) >= Self.patience else { return nil }
        readings += fans.map { .init(fan: $0.label, asked: $0.targetRPM, reached: $0.currentRPM) }
        steadyReadings = 0
        step += 1
        stepStarted = now
        return step == Self.steps.count ? FanCheckResult(date: now, readings: readings) : nil
    }
}

public struct FanCheckResult: Codable, Sendable, Equatable {
    public struct Reading: Codable, Sendable, Equatable {
        public let fan: String
        public let asked: Double
        public let reached: Double

        public var isGood: Bool { FanCheckResult.isClose(reached, to: asked) }
    }

    public let date: Date
    public let readings: [Reading]

    public var isGood: Bool { !readings.isEmpty && readings.allSatisfy(\.isGood) }

    /// One sentence saying what the check found.
    public var summary: String {
        guard let worst = readings.filter({ !$0.isGood }).max(by: { abs($0.asked - $0.reached) < abs($1.asked - $1.reached) }) else {
            let top = readings.map(\.reached).max() ?? 0
            return "Working well. It reached \(Self.text(top)) rpm."
        }
        if worst.reached < 200 {
            return "\(worst.fan) didn’t spin. It may be blocked or need a repair."
        }
        return "\(worst.fan) ran at \(Self.text(worst.reached)) rpm when asked for \(Self.text(worst.asked)). It may be blocked or worn."
    }

    static func isClose(_ rpm: Double, to target: Double) -> Bool {
        abs(rpm - target) <= max(150, target * 0.06)
    }

    private static func text(_ rpm: Double) -> String { Int(rpm.rounded()).formatted(.number) }
}
