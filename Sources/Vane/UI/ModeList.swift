// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import AppKit
import VaneCore

/// The four modes and cool down: a column in the window, two rows in the menu bar panel.
struct ModeList: View {
    let controller: FanController
    var isColumn = true

    var body: some View {
        if isColumn {
            VStack(spacing: 3) { buttons }
        } else {
            let modes = FanMode.allCases
            VStack(spacing: 4) {
                HStack(spacing: 4) { ForEach(modes.prefix(3)) { button($0) } }
                HStack(spacing: 4) {
                    ForEach(modes.dropFirst(3)) { button($0) }
                    coolDown
                }
            }
        }
    }

    @ViewBuilder
    private var buttons: some View {
        ForEach(FanMode.allCases) { button($0) }
        coolDown
    }

    private func button(_ mode: FanMode) -> some View {
        let selected = !controller.isCoolingDown && controller.mode == mode
        return Button(mode.title) {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            controller.select(mode)
        }
        .buttonStyle(PillStyle(selected: selected, isColumn: isColumn))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .disabled(!controller.canUse(mode))
        .help(help(for: mode))
    }

    private var coolDown: some View {
        let cooling = controller.isCoolingDown
        return Button(cooling ? "Stop, \(controller.cooldownSecondsRemaining) s" : "Cool down") {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            controller.triggerCooldown(seconds: 60)
        }
        .buttonStyle(PillStyle(selected: cooling, isColumn: isColumn))
        .monospacedDigit()
        .help(cooling ? "Stop cooling and go back to \(controller.mode.title)" : "Run at full speed for 60 seconds, then go back to the current mode (⌘B)")
    }

    private func help(for mode: FanMode) -> String {
        guard controller.canUse(mode) else { return "\(mode.title) needs a temperature reading" }
        if mode == .custom, controller.mode == .custom, controller.isHoldingSpeed {
            return "Click to follow your curve again"
        }
        return "\(mode.summary) (⌘\((FanMode.allCases.firstIndex(of: mode) ?? 0) + 1))"
    }
}

/// A choice that fills with ink when it is the current one.
struct PillStyle: ButtonStyle {
    let selected: Bool
    var isColumn = true
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        configuration.label
            .font(.vane(isColumn ? 16 : 14.5, selected ? .bold : .medium))
            .lineLimit(1)
            .padding(.horizontal, isColumn ? 16 : 6)
            .frame(maxWidth: .infinity, minHeight: isColumn ? 42 : 38, alignment: isColumn ? .leading : .center)
            .foregroundStyle(selected ? Skin.surface : Skin.ink)
            .background(selected ? Skin.ink : Skin.ink.opacity(hovering && isEnabled ? 0.08 : 0), in: shape)
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
            .contentShape(shape)
            .onHover { hovering = $0 }
    }
}
