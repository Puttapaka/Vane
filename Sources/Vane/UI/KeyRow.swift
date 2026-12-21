// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import AppKit
import VaneCore

/// Metal keys set in a dark channel: four modes, plus a momentary cool-down key in the main window.
struct KeyRow: View {
    let controller: FanController
    var compact = false

    private var cooling: Bool { controller.cooldownSecondsRemaining > 0 }

    var body: some View {
        HStack(spacing: compact ? 4 : 5) {
            ForEach(Array(FanMode.allCases.enumerated()), id: \.element) { index, mode in
                Button {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    controller.select(mode)
                } label: {
                    label(mode.title, detail: detail(for: mode), profile: SpeedProfile(mode), isDown: isDown(mode))
                }
                .buttonStyle(KeyStyle(isDown: isDown(mode), celsius: controller.primaryTemperature, compact: compact))
                .accessibilityAddTraits(isDown(mode) ? .isSelected : [])
                .help(help(for: mode, index: index))
            }
            if !compact {
                Button {
                    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                    controller.triggerCooldown(seconds: 60)
                } label: {
                    label(
                        cooling ? "Stop cooling" : "Cool down",
                        detail: cooling ? "\(controller.cooldownSecondsRemaining) s left" : "Full speed for 60 s",
                        profile: .burst,
                        isDown: cooling
                    )
                }
                .buttonStyle(KeyStyle(
                    isDown: cooling,
                    celsius: controller.primaryTemperature,
                    compact: false,
                    lit: cooling ? Double(controller.cooldownSecondsRemaining) / 60 : 1
                ))
                .help("Run at full speed for 60 seconds, then go back to the current mode (⌘B)")
            }
        }
        .padding(.horizontal, compact ? 5 : 6)
        .padding(.vertical, compact ? 5 : 7)
        .frame(height: compact ? 48 : 92)
        .background(Recess())
        .clipped() // Light stays in the channel.
    }

    private func isDown(_ mode: FanMode) -> Bool {
        !cooling && controller.mode == mode
    }

    private func detail(for mode: FanMode) -> String {
        switch mode {
        case .auto: "macOS decides"
        case .silent: "Slow until it’s hot"
        case .boost: "Full speed"
        case .custom: controller.isHoldingSpeed && controller.mode == .custom ? "Held by hand" : "Follows your curve"
        }
    }

    private func help(for mode: FanMode, index: Int) -> String {
        if mode == .custom, controller.mode == .custom, controller.isHoldingSpeed {
            return "Click to follow your curve again"
        }
        return "\(mode.summary) (⌘\(index + 1))"
    }

    @ViewBuilder
    private func label(_ title: String, detail: String, profile: SpeedProfile, isDown: Bool) -> some View {
        VStack(alignment: compact ? .center : .leading, spacing: 0) {
            if !compact {
                ProfileGlyph(profile: profile, isLit: isDown, celsius: controller.primaryTemperature)
                Spacer(minLength: 0)
            }
            Text(title)
                .font(.system(size: compact ? 12 : 14, weight: .semibold))
                .foregroundStyle(Skin.ink)
            if !compact {
                Text(detail)
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(Skin.inkSecondary)
                    .padding(.top, 1)
            }
        }
        .lineLimit(1)
        .padding(.leading, compact ? 0 : 18)
        .padding(.vertical, compact ? 0 : 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: compact ? .center : .leading)
    }
}

/// How each mode runs the fan over time, as seven bar heights.
private struct SpeedProfile {
    let heights: [Double]
    static let burst = SpeedProfile(heights: [0.3, 1, 1, 1, 1, 0.3, 0.3])

    init(heights: [Double]) { self.heights = heights }

    init(_ mode: FanMode) {
        switch mode {
        case .auto: heights = [0.35, 0.5, 0.8, 0.6, 0.4, 0.65, 0.5]
        case .silent: heights = [0.2, 0.2, 0.2, 0.2, 0.25, 0.4, 0.65]
        case .boost: heights = [1, 1, 1, 1, 1, 1, 1]
        case .custom: heights = [0.15, 0.25, 0.38, 0.52, 0.68, 0.84, 1]
        }
    }
}

/// Slots milled through the key. Light shows through them while the key is down.
private struct ProfileGlyph: View {
    let profile: SpeedProfile
    let isLit: Bool
    let celsius: Double
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .bottom, spacing: 2.5) {
            ForEach(Array(profile.heights.enumerated()), id: \.offset) { _, height in
                RoundedRectangle(cornerRadius: 0.75)
                    .fill(isLit ? Heat.mark(celsius) : Color.black.opacity(colorScheme == .dark ? 0.55 : 0.45))
                    .frame(width: 3, height: 18 * height)
            }
        }
        .frame(height: 18, alignment: .bottom)
        .shadow(color: isLit ? Heat.light(celsius).opacity(0.7) : .white.opacity(colorScheme == .dark ? 0.10 : 0.7), radius: isLit ? 4 : 0, y: isLit ? 0 : 0.5)
        .accessibilityHidden(true)
    }
}

/// A metal cap standing in the channel. When down it sits lower and light escapes around its edge.
struct KeyStyle: ButtonStyle {
    let isDown: Bool
    let celsius: Double
    let compact: Bool
    /// Share of the edge that is lit. Cool down uses it as a countdown.
    var lit: Double = 1
    @State private var hovering = false
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        let sunk = isDown || configuration.isPressed
        let isDark = colorScheme == .dark
        let cap = RoundedRectangle(cornerRadius: compact ? 5 : 7, style: .continuous)

        configuration.label
            .background {
                cap.fill(LinearGradient(
                    colors: sunk ? [Skin.sunk, Skin.keyBottom] : [Skin.keyTop, Skin.keyBottom],
                    startPoint: .top,
                    endPoint: .bottom
                ))
                .brightness(hovering && !sunk ? 0.03 : 0)
                .shadow(color: .black.opacity(sunk ? 0 : 0.8), radius: 3, y: 3)
            }
            .overlay {
                // Chamfer: light along the top edge, shade along the bottom.
                cap.strokeBorder(
                    LinearGradient(
                        colors: sunk
                            ? [.black.opacity(0.45), .white.opacity(isDark ? 0.10 : 0.35)]
                            : [.white.opacity(isDark ? 0.34 : 1), .white.opacity(isDark ? 0.05 : 0.25), .black.opacity(isDark ? 0.45 : 0.28)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
            }
            .background {
                if isDown {
                    ZStack {
                        cap.trim(from: 0, to: lit).stroke(Heat.light(celsius).opacity(0.75), lineWidth: 6).blur(radius: 4)
                        cap.trim(from: 0, to: lit).stroke(Heat.light(celsius, lift: 0.15), lineWidth: 2)
                    }
                    .transition(.opacity)
                }
            }
            .scaleEffect(sunk ? 0.985 : 1)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.14), value: sunk)
            .animation(.linear(duration: 1), value: lit)
    }
}
