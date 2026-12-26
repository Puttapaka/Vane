// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import AppKit
import VaneCore

/// Tells the controller which apps are open, so app rules can apply.
@MainActor
final class AppWatcher {
    private var observers: [NSObjectProtocol] = []

    init(controller: FanController) {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak controller] _ in
                Task { @MainActor in
                    if let controller { Self.report(to: controller) }
                }
            })
        }
        Self.report(to: controller)
    }

    func stop() {
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
    }

    private static func report(to controller: FanController) {
        let open = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }
        controller.setRunningApps(Set(open.compactMap(\.bundleIdentifier)))
    }
}
