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

    /// Taller when there are curves to switch between.
    static func size(for controller: FanController) -> CGSize {
        CGSize(width: 340, height: controller.curves.count > 1 ? 338 : 300)
    }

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

            if controller.curves.count > 1 { curves }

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
        .frame(width: Self.size(for: controller).width, height: Self.size(for: controller).height)
        .background(Skin.body)
    }

    private var curves: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(controller.curves) { curve in
                    let selected = controller.mode == .custom && !cooling && !controller.isHoldingSpeed
                        && curve.id == controller.activeCurveID
                    Button { controller.useCurve(curve.id) } label: {
                        Text(curve.name)
                            .font(.vane(12, .semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                    }
                    .buttonStyle(ChipStyle(selected: selected))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .disabled(!controller.canUse(.custom))
                }
            }
            .padding(.horizontal, 18)
        }
        .frame(height: 38)
        .background(Skin.frame.opacity(0.12))
    }
}
