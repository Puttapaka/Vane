// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import Foundation

/// Runs the fan in a chosen mode for as long as an app is open.
public struct AppRule: Codable, Identifiable, Sendable, Equatable {
    /// The app's bundle identifier.
    public let id: String
    public var name: String
    public var path: String
    public var mode: FanMode

    public init(id: String, name: String, path: String, mode: FanMode) {
        self.id = id
        self.name = name
        self.path = path
        self.mode = mode
    }
}

/// The part of the day in which the fan stays quiet. Times are minutes after midnight, and may pass midnight.
public struct QuietHours: Codable, Sendable, Equatable {
    public var isOn = false
    public var start = 22 * 60
    public var end = 7 * 60

    public init(isOn: Bool = false, start: Int = 22 * 60, end: Int = 7 * 60) {
        self.isOn = isOn
        self.start = start
        self.end = end
    }

    public func contains(minute: Int) -> Bool {
        start <= end ? (start..<end).contains(minute) : minute >= start || minute < end
    }

    public func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return contains(minute: (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
    }

    /// A time of day as the user's region writes it.
    public static func text(_ minute: Int) -> String {
        let date = Calendar.current.date(bySettingHour: minute / 60 % 24, minute: minute % 60, second: 0, of: Date()) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}

/// Why Vane chose the mode by itself. An open app comes before quiet hours, because it is the more specific wish.
public enum Automation: Sendable, Equatable {
    case app(AppRule)
    case quietHours(QuietHours)

    public var mode: FanMode {
        switch self {
        case .app(let rule): rule.mode
        case .quietHours: .silent
        }
    }

    public var label: String {
        switch self {
        case .app(let rule): "\(rule.mode.title) while \(rule.name) is open"
        case .quietHours(let hours): "Quiet hours until \(QuietHours.text(hours.end))"
        }
    }
}

/// A fan curve with a name.
public struct SavedCurve: Codable, Identifiable, Sendable, Equatable {
    public let id: UUID
    public var name: String
    public var points: [CurvePoint]

    public static let most = 6

    public init(id: UUID = UUID(), name: String, points: [CurvePoint]) {
        self.id = id
        self.name = name
        self.points = points
    }
}
