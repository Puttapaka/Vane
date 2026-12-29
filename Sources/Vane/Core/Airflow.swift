// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import Foundation

/// How a fan's real speed is shown: how fast its blades turn on screen and how its air moves.
public enum Airflow {
    /// Slower than this counts as stopped.
    public static let stoppedBelow = 200.0

    /// From 0 when the fan is stopped to 1 at full speed. A turning fan never looks stopped.
    public static func drive(rpm: Double, maxRPM: Double) -> Double {
        guard rpm.isFinite, maxRPM > 0, rpm >= stoppedBelow else { return 0 }
        return 0.12 + 0.88 * max(0, min(1, (rpm / maxRPM - 0.3) / 0.7))
    }

    /// Turns per second on screen. Real fans turn too fast to see, so this is slower, but always in the same order.
    public static func turns(drive: Double) -> Double {
        drive <= 0 ? 0 : 0.10 + 2.0 * pow(min(1, drive), 1.4)
    }

    /// How fast air leaves the fan, in points a second. Each step up in speed grows it by the same factor.
    public static func pace(drive: Double) -> Double {
        drive <= 0 ? 0 : 45 * pow(9, min(1, drive))
    }

    /// How far the air reaches past the fins.
    public static func reach(drive: Double) -> Double {
        drive <= 0 ? 0 : 60 + 130 * min(1, drive)
    }
}
