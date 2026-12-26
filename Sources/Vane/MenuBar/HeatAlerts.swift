// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import AppKit
import UserNotifications

/// Shows a notification when heat makes Vane hand the fan back. Off until the user turns it on.
@MainActor
final class HeatAlerts: NSObject, UNUserNotificationCenterDelegate {
    static let shared = HeatAlerts()
    static let key = "vane.heatAlerts"

    /// Notifications only work for an app in a bundle; asking for them anywhere else ends the program.
    static var isAvailable: Bool { Bundle.main.bundlePath.hasSuffix(".app") && Bundle.main.bundleIdentifier != nil }

    private var center: UNUserNotificationCenter { .current() }

    func start() {
        guard Self.isAvailable else { return }
        center.delegate = self
    }

    /// Asks macOS for permission the first time. False if the user has said no.
    func allow() async -> Bool {
        guard Self.isAvailable else { return false }
        return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func send(_ message: String) {
        guard Self.isAvailable, UserDefaults.standard.bool(forKey: Self.key) else { return }
        let content = UNMutableNotificationContent()
        content.title = "Your Mac is hot"
        content.body = message
        content.sound = .default
        // One identifier, so a new alert replaces the last instead of piling up.
        center.add(UNNotificationRequest(identifier: "vane.heat", content: content, trigger: nil))
    }

    /// Also shown while Vane is in front.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
