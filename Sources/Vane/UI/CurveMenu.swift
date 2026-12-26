// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import VaneCore

/// Lets the window place the menu under its button and keep it inside the window.
struct CurveMenuAnchor: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

/// Which temperature the curve follows, with each one's current reading.
struct CurveMenu: View {
    @Bindable var controller: FanController
    let onClose: () -> Void

    static let size = CGSize(width: 196, height: 152)

    var body: some View {
        let plate = RoundedRectangle(cornerRadius: 9, style: .continuous)
        VStack(spacing: 0) {
            ForEach(CurveSensorSource.allCases) { source in
                let selected = controller.curveSensorSource == source
                Button {
                    controller.curveSensorSource = source
                    onClose()
                } label: {
                    HStack(spacing: 9) {
                        Capsule()
                            .fill(selected ? Heat.color(celsius(of: source)) : .clear)
                            .frame(width: 3, height: 13)
                        Text(source == .peak ? "Hottest part" : source.title)
                            .fontWeight(selected ? .bold : .medium)
                        Spacer()
                        Text(controller.hasTemperatures ? controller.temperatureUnit.format(celsius(of: source), decimals: 0) : "–")
                            .monospacedDigit()
                            .foregroundStyle(Skin.inkSecondary)
                    }
                }
                .buttonStyle(MenuRowStyle())
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Skin.line.frame(height: 1).padding(.vertical, 5)
            Button {
                controller.resetCurveToDefault()
                onClose()
            } label: {
                HStack { Text("Reset curve").padding(.leading, 12); Spacer() }
            }
            .buttonStyle(MenuRowStyle())
        }
        .padding(6)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Skin.tunnel, in: plate)
        .overlay(plate.strokeBorder(Skin.line, lineWidth: 1))
        .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
        .background {
            Button("Close", action: onClose)
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Temperature the curve follows")
    }

    private func celsius(of source: CurveSensorSource) -> Double {
        controller.sensors.first { $0.id == source.rawValue }?.celsius ?? controller.primaryTemperature
    }
}

private struct MenuRowStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.vane(13))
            .foregroundStyle(Skin.ink)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(
                Skin.line.opacity(configuration.isPressed ? 0.8 : (hovering ? 0.45 : 0)),
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}
