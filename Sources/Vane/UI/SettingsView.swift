// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import AppKit
import VaneCore

/// Settings, in the same colours and type as the main window.
struct SettingsView: View {
    @Bindable var controller: FanController

    private let margin: CGFloat = 28
    @AppStorage("vane.movingAir") private var movingAir = true
    private var celsius: Double { controller.primaryTemperature }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text("Settings")
                    .font(.vane(32))
                    .foregroundStyle(Skin.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                unitKeys
            }
            .padding(.horizontal, margin)
            .padding(.top, 4)
            .padding(.bottom, 20)

            heading("Show in the menu bar")
            menuBarKeys

            heading("Hand the fan back to macOS")
                .padding(.top, 10)
            row(
                "When it gets too hot",
                detail: "At \(controller.temperatureUnit.format(92, decimals: 0)), if you’re in Silent or Custom",
                isOn: $controller.autoSafetyOverride
            )
            Divider().overlay(Skin.line).padding(.horizontal, margin)
            row("On battery power", detail: "You can choose another mode until you reconnect power.", isOn: $controller.autoOnBattery)
            Divider().overlay(Skin.line).padding(.horizontal, margin)
            row("When Vane quits", isOn: $controller.restoreAutoOnQuit)
            Divider().overlay(Skin.line).padding(.horizontal, margin)

            heading("App")
                .padding(.top, 10)
            row(
                "Open at login",
                isOn: Binding(
                    get: { controller.launchAtLoginEnabled },
                    set: { controller.toggleLaunchAtLogin($0) }
                )
            )
            Divider().overlay(Skin.line).padding(.horizontal, margin)
            row("Hide the Dock icon", isOn: $controller.hideDockIcon)
            Divider().overlay(Skin.line).padding(.horizontal, margin)
            row("Show air moving", detail: "Only while you’re using the window", isOn: $movingAir)

            if !controller.hardwareStatus.isSimulated {
                Divider().overlay(Skin.line).padding(.horizontal, margin)
                fanAccess
            }

            if let error = controller.lastErrorMessage {
                Divider().overlay(Skin.line).padding(.horizontal, margin)
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.vane(12))
                    .foregroundStyle(Skin.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, margin)
                    .padding(.vertical, 12)
            }

            Divider().overlay(Skin.line).padding(.horizontal, margin)
            CreditFooter()
        }
        .padding(.bottom, 10)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .background(Skin.body.ignoresSafeArea())
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.vane(12))
            .foregroundStyle(Skin.inkSecondary)
            .padding(.horizontal, margin)
            .padding(.vertical, 8)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: - Keys

    private var unitKeys: some View {
        HStack(spacing: 4) {
            ForEach(TemperatureUnit.allCases) { unit in
                let selected = controller.temperatureUnit == unit
                Button {
                    controller.temperatureUnit = unit
                } label: {
                    Text(unit.symbol)
                        .font(.vane(13, .semibold))
                        .frame(width: 44, height: 28)
                }
                .buttonStyle(ChipStyle(selected: selected))
                .accessibilityLabel(unit == .celsius ? "Celsius" : "Fahrenheit")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    /// Each key shows what the menu bar will look like, with the current readings.
    private var menuBarKeys: some View {
        HStack(spacing: 5) {
            ForEach(MenuBarStyle.allCases) { style in
                let selected = controller.menuBarStyle == style
                Button {
                    controller.menuBarStyle = style
                } label: {
                    VStack(spacing: 8) {
                        menuBarPreview(style)
                            .frame(height: 18)
                        Text(caption(for: style))
                            .font(.vane(11))
                            .foregroundStyle(selected ? Skin.onFrame : Skin.onFrameSecondary)
                        Capsule()
                            .fill(selected ? Heat.color(max(46, celsius)) : .clear)
                            .frame(width: 22, height: 3)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.white.opacity(selected ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(style.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 7)
        .frame(height: 86)
        .background(Skin.frame)
    }

    private func menuBarPreview(_ style: MenuBarStyle) -> some View {
        let speed = "\(Int(controller.primaryRPM.rounded()))"
        let temperature = controller.temperatureText
        return HStack(spacing: 5) {
            Image(nsImage: StatusBarController.flowIcon(
                openness: CGFloat(controller.fans.first?.currentFraction ?? 0),
                solid: controller.mode != .auto || controller.cooldownSecondsRemaining > 0
            ))
            if style == .both || style == .rpmOnly { Text(speed) }
            if style == .both || style == .tempOnly { Text(temperature) }
        }
        .font(.vane(12, .semibold))
        .monospacedDigit()
        .foregroundStyle(Skin.onFrame)
        .lineLimit(1)
        .fixedSize()
    }

    private func caption(for style: MenuBarStyle) -> String {
        switch style {
        case .both: "Both"
        case .rpmOnly: "Speed"
        case .tempOnly: "Temperature"
        case .iconOnly: "Icon only"
        }
    }

    // MARK: - Rows

    private func row(_ title: String, detail: String? = nil, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { rowLabel(title, detail: detail) }
            .toggleStyle(HeatSwitchStyle(celsius: celsius, margin: margin))
    }

    private func rowLabel(_ title: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.vane(14, .semibold))
                .foregroundStyle(Skin.ink)
            if let detail {
                Text(detail)
                    .font(.vane(12))
                    .foregroundStyle(Skin.inkSecondary)
            }
        }
    }

    private var fanAccess: some View {
        let allowed = controller.isPasswordlessEnabled
        let outdated = allowed && controller.isHelperOutdated
        return HStack(spacing: 8) {
            rowLabel(
                allowed ? "Fan access is on" : "Fan access is off",
                detail: controller.isChangingAccess
                    ? "Waiting for your password"
                    : outdated
                        ? "An update is ready for the fan helper"
                        : allowed ? "Speed changes don’t need your password" : "macOS will ask for your password once"
            )
            Spacer()
            if outdated {
                accessKey("Update", label: "Update the fan helper", action: controller.enablePasswordlessControl)
            }
            if allowed {
                accessKey("Remove", label: "Remove fan access", action: controller.disablePasswordlessControl)
            } else {
                accessKey("Allow", label: "Allow fan access", action: controller.enablePasswordlessControl)
            }
        }
        .padding(.horizontal, margin)
        .frame(minHeight: 60)
    }

    private func accessKey(_ title: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.vane(12, .semibold))
                .frame(width: 72, height: 28)
        }
        .buttonStyle(ChipStyle(selected: false))
        .accessibilityLabel(label)
        .disabled(controller.isChangingAccess)
        .opacity(controller.isChangingAccess ? 0.5 : 1)
    }
}

/// A switch whose colour is the current temperature.
private struct HeatSwitchStyle: ToggleStyle {
    let celsius: Double
    let margin: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            configuration.isOn.toggle()
        } label: {
            HStack {
                configuration.label
                Spacer()
                track(isOn: configuration.isOn)
            }
            .padding(.horizontal, margin)
            .padding(.vertical, 8)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }

    private func track(isOn: Bool) -> some View {
        Capsule()
            .fill(isOn ? Heat.color(max(46, celsius)) : Skin.line)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                    .padding(3)
            }
            .frame(width: 44, height: 26)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isOn)
    }
}

/// A small outlined button. Filled with ink when it is the current choice.
private struct ChipStyle: ButtonStyle {
    let selected: Bool
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6)
        configuration.label
            .foregroundStyle(selected ? Skin.tunnel : Skin.ink)
            .background(selected ? Skin.ink : Skin.line.opacity(hovering ? 0.4 : 0), in: shape)
            .overlay(shape.strokeBorder(selected ? .clear : Skin.line, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(shape)
            .onHover { hovering = $0 }
    }
}
