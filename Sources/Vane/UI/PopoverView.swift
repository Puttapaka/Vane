// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import VaneCore

/// Menu bar panel: the same tunnel and modes at a smaller size.
struct PopoverView: View {
    let controller: FanController
    let onOpenMainWindow: () -> Void
    let onQuit: () -> Void

    static let size = CGSize(width: 340, height: 300)

    @State private var draftRPM: Double?

    private var cooling: Bool { controller.cooldownSecondsRemaining > 0 }

    var body: some View {
        VStack(spacing: 0) {
            Readouts(controller: controller, draftRPM: draftRPM, compact: true)
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 10)

            TunnelView(controller: controller, compact: true, draftRPM: $draftRPM)

            ModeBar(controller: controller, compact: true)

            HStack(spacing: 16) {
                Button(cooling ? "Stop cooling, \(controller.cooldownSecondsRemaining) s" : "Cool down for 60 s") {
                    controller.triggerCooldown(seconds: 60)
                }
                .buttonStyle(QuietButtonStyle(prominent: true))
                .monospacedDigit()
                Spacer()
                Button("Open Vane", action: onOpenMainWindow)
                    .buttonStyle(QuietButtonStyle())
                Button("Quit", action: onQuit)
                    .buttonStyle(QuietButtonStyle())
            }
            .padding(.horizontal, 18)
            .frame(height: 42)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Skin.body)
    }
}
