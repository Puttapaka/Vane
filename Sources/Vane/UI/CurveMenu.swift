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
                            .fill(selected ? Heat.mark(celsius(of: source)) : .clear)
                            .frame(width: 3, height: 13)
                        Text(source == .peak ? "Hottest part" : source.title)
                            .fontWeight(selected ? .semibold : .regular)
                        Spacer()
                        Text(controller.temperatureUnit.format(celsius(of: source), decimals: 0))
                            .monospacedDigit()
                            .foregroundStyle(Skin.inkSecondary)
                    }
                }
                .buttonStyle(MenuRowStyle())
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Seam().padding(.vertical, 4)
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
        .background(LinearGradient(colors: [Skin.keyTop, Skin.keyBottom], startPoint: .top, endPoint: .bottom), in: plate)
        .overlay(plate.strokeBorder(
            LinearGradient(colors: [.white.opacity(0.35), .black.opacity(0.35)], startPoint: .top, endPoint: .bottom),
            lineWidth: 1
        ))
        .shadow(color: .black.opacity(0.55), radius: 12, y: 6)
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
            .font(.system(size: 12.5))
            .foregroundStyle(Skin.ink)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(
                Skin.sunk.opacity(configuration.isPressed ? 1 : (hovering ? 0.65 : 0)),
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}
