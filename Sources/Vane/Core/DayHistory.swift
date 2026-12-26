// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import Foundation

/// One minute of the day: how hot it got, how fast the fan ran, and which app was working hardest.
public struct DayMinute: Codable, Sendable, Equatable {
    public let date: Date
    public let maxTemp: Double
    public let averageRPM: Double
    public let app: String?
}

/// The last 24 hours, minute by minute. Kept in a file on this Mac so it survives a restart, and nowhere else.
struct DayHistory {
    static let length: TimeInterval = 24 * 3600

    private(set) var minutes: [DayMinute] = []
    private let url: URL?
    private var current: (start: Date, maxTemp: Double, rpmSum: Double, count: Int, apps: [String: Double])?
    private var unsaved = 0

    static var defaultURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Vane/day.json")
    }

    init(url: URL?, now: Date = Date()) {
        self.url = url
        guard let url, let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode([DayMinute].self, from: data) else { return }
        minutes = saved.filter { $0.date <= now && now.timeIntervalSince($0.date) < Self.length }
    }

    /// Adds a reading. Returns true when a minute was completed.
    mutating func add(temperature: Double, rpm: Double, app: BusyApp?, at date: Date) -> Bool {
        let start = Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60)
        var finished = false
        if let current, current.start != start { finished = close() }
        var minute = current ?? (start, temperature, 0, 0, [:])
        minute.maxTemp = max(minute.maxTemp, temperature)
        minute.rpmSum += rpm
        minute.count += 1
        if let app { minute.apps[app.name, default: 0] += app.percent }
        current = minute
        return finished
    }

    private mutating func close() -> Bool {
        guard let done = current else { return false }
        current = nil
        // The clock can be set back. Keep the list in order.
        minutes.removeAll { $0.date >= done.start || done.start.timeIntervalSince($0.date) >= Self.length }
        minutes.append(DayMinute(
            date: done.start,
            maxTemp: done.maxTemp,
            averageRPM: done.rpmSum / Double(max(1, done.count)),
            app: done.apps.max { $0.value < $1.value }?.key
        ))
        unsaved += 1
        if unsaved >= 10 { save() }
        return true
    }

    mutating func finish() {
        _ = close()
        save()
    }

    private mutating func save() {
        unsaved = 0
        guard let url, let data = try? JSONEncoder().encode(minutes) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// A made-up day, for previews.
    mutating func fillWithSample(now: Date) {
        minutes = (1...1439).reversed().compactMap { ago in
            let date = now.addingTimeInterval(Double(-ago) * 60)
            let t = Double(1440 - ago) / 1440
            if t > 0.30 && t < 0.52 { return nil } // Asleep.
            let work = max(0, sin(t * 9.4)) * 26 + sin(t * 70) * 5
            let temp = 46 + work + sin(t * 331) * 2
            return DayMinute(date: date, maxTemp: temp, averageRPM: 1300 + max(0, temp - 48) * 105, app: temp > 66 ? "DaVinci Resolve" : "Safari")
        }
    }
}
