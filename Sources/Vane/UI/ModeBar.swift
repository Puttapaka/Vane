// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import AppKit
import VaneCore

/// The dark band of modes under the tunnel, plus cool down in the main window.
struct ModeBar: View {
    let controller: FanController
    var compact = false

    private var cooling: Bool { controller.cooldownSecondsRemaining > 0 }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(FanMode.allCases.enumerated()), id: \.element) { index, mode in
                let selected = !cooling && controller.mode == mode
                Button {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    controller.select(mode)
                } label: {
                    label(mode.title, spread: FlowGlyph.spread(for: mode), selected: selected)
                }
                .buttonStyle(ModeButtonStyle(selected: selected))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .disabled(!controller.canUse(mode))
                .help(help(for: mode, index: index))
            }
            if !compact {
                Button {
                    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                    controller.triggerCooldown(seconds: 60)
                } label: {
                    label(
                        cooling ? "Stop, \(controller.cooldownSecondsRemaining) s" : "Cool down",
                        spread: [1, 1, 0.3],
                        selected: cooling,
                        remaining: cooling ? Double(controller.cooldownSecondsRemaining) / 60 : 1
                    )
                }
                .buttonStyle(ModeButtonStyle(selected: cooling))
                .help(cooling ? "Stop cooling and go back to \(controller.mode.title)" : "Run at full speed for 60 seconds, then go back to the current mode (⌘B)")
            }
        }
        .padding(.horizontal, compact ? 6 : 12)
        .frame(height: compact ? 58 : 78)
        .background(Skin.frame)
    }

    private func help(for mode: FanMode, index: Int) -> String {
        guard controller.canUse(mode) else { return "\(mode.title) needs a temperature reading" }
        if mode == .custom, controller.mode == .custom, controller.isHoldingSpeed {
            return "Click to follow your curve again"
        }
        return "\(mode.summary) (⌘\(index + 1))"
    }

    private func label(_ title: String, spread: [Double], selected: Bool, remaining: Double = 1) -> some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 7) {
            FlowGlyph(spread: spread, remaining: remaining)
                .stroke(
                    selected ? Heat.color(max(46, controller.primaryTemperature)) : Skin.onFrameSecondary.opacity(0.75),
                    style: StrokeStyle(lineWidth: selected ? 1.8 : 1.2, lineCap: .round)
                )
                .frame(width: compact ? 34 : 48, height: compact ? 14 : 20)
            Text(title)
                .font(.vane(compact ? 13 : 16, selected ? .bold : .medium))
                .monospacedDigit()
                .foregroundStyle(selected ? Skin.onFrame : Skin.onFrameSecondary)
                .lineLimit(1)
        }
        .padding(.leading, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

private struct ModeButtonStyle: ButtonStyle {
    let selected: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                Color.white.opacity(selected ? 0.10 : (hovering && isEnabled ? 0.05 : 0)),
                in: RoundedRectangle(cornerRadius: 6)
            )
            .padding(.vertical, 6)
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.15), value: selected)
    }
}

/// Five air lines whose spread along the way shows how a mode runs the fan.
struct FlowGlyph: Shape {
    /// Spread at the start, middle and end, from 0 to 1.
    let spread: [Double]
    /// Share of the length to draw. Cool down uses it as a countdown.
    var remaining: Double = 1

    static func spread(for mode: FanMode) -> [Double] {
        switch mode {
        case .auto: [0.45, 0.8, 0.45]
        case .silent: [0.16, 0.16, 0.42]
        case .boost: [1, 1, 1]
        case .custom: [0.12, 0.5, 1]
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for index in -2...2 {
            func point(_ x: CGFloat, _ spread: Double) -> CGPoint {
                CGPoint(x: rect.minX + rect.width * x, y: rect.midY + rect.height / 2 * CGFloat(index) / 2 * spread)
            }
            path.move(to: point(0, spread[0]))
            path.addCurve(to: point(0.5, spread[1]), control1: point(0.22, spread[0]), control2: point(0.28, spread[1]))
            path.addCurve(to: point(1, spread[2]), control1: point(0.72, spread[1]), control2: point(0.78, spread[2]))
        }
        guard remaining < 1 else { return path }
        return path.intersection(Path(CGRect(x: rect.minX, y: rect.minY - 4, width: rect.width * remaining, height: rect.height + 8)))
    }
}
