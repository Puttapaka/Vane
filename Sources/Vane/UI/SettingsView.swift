// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import AppKit
import VaneCore

/// Settings, built from the same metal, channels and light as the main window.
struct SettingsView: View {
    @Bindable var controller: FanController

    private let margin: CGFloat = 24
    private var celsius: Double { controller.primaryTemperature }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text("Settings")
                    .font(.reading(26))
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
            Seam()
            row("On battery power", detail: "You can choose another mode until you reconnect power.", isOn: $controller.autoOnBattery)
            Seam()
            row("When Vane quits", isOn: $controller.restoreAutoOnQuit)
            Seam()

            heading("App")
                .padding(.top, 10)
            row(
                "Open at login",
                isOn: Binding(
                    get: { controller.launchAtLoginEnabled },
                    set: { controller.toggleLaunchAtLogin($0) }
                )
            )
            Seam()
            row("Hide the Dock icon", isOn: $controller.hideDockIcon)

            if !controller.hardwareStatus.isSimulated {
                Seam()
                fanAccess
            }

            if let error = controller.lastErrorMessage {
                Seam()
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Skin.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, margin)
                    .padding(.vertical, 12)
            }

            Seam()
            CreditFooter()
        }
        .padding(.bottom, 10)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .background(Skin.body.ignoresSafeArea())
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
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
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Skin.ink)
                        .frame(width: 46, height: 28)
                }
                .buttonStyle(KeyStyle(isDown: selected, celsius: celsius, compact: true))
                .accessibilityLabel(unit == .celsius ? "Celsius" : "Fahrenheit")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(5)
        .background(Recess())
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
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
                            .font(.system(size: 11))
                            .foregroundStyle(Skin.inkSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .buttonStyle(KeyStyle(isDown: selected, celsius: celsius, compact: false))
                .accessibilityLabel(style.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 7)
        .frame(height: 78)
        .background(Recess())
        .clipped()
    }

    private func menuBarPreview(_ style: MenuBarStyle) -> some View {
        let speed = "\(Int(controller.primaryRPM.rounded()))"
        let temperature = controller.temperatureUnit.format(celsius, decimals: 0)
        return HStack(spacing: 5) {
            Image(nsImage: StatusBarController.ventIcon(
                openness: CGFloat(controller.fans.first?.currentFraction ?? 0),
                solid: controller.mode != .auto
            ))
            if style == .both || style == .rpmOnly { Text(speed) }
            if style == .both || style == .tempOnly { Text(temperature) }
        }
        .font(.system(size: 12, weight: .medium))
        .monospacedDigit()
        .foregroundStyle(Skin.ink)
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
            .toggleStyle(MetalSwitchStyle(celsius: celsius, margin: margin))
    }

    private func rowLabel(_ title: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Skin.ink)
            if let detail {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Skin.inkSecondary)
            }
        }
    }

    private var fanAccess: some View {
        let allowed = controller.isPasswordlessEnabled
        return HStack {
            rowLabel(
                allowed ? "Fan access is on" : "Fan access is off",
                detail: allowed ? "Speed changes don’t need your password" : "macOS will ask for your password once"
            )
            Spacer()
            Button {
                if allowed {
                    controller.disablePasswordlessControl()
                } else {
                    controller.enablePasswordlessControl()
                }
            } label: {
                Text(allowed ? "Remove" : "Allow")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Skin.ink)
                    .frame(width: 76, height: 26)
            }
            .buttonStyle(KeyStyle(isDown: false, celsius: celsius, compact: true))
            .padding(5)
            .background(Recess())
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .accessibilityLabel(allowed ? "Remove fan access" : "Allow fan access")
        }
        .padding(.horizontal, margin)
        .frame(minHeight: 60)
    }
}

/// A metal slider in a short channel. Sliding it on uncovers the light behind it.
private struct MetalSwitchStyle: ToggleStyle {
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
        let cap = RoundedRectangle(cornerRadius: 5, style: .continuous)
        return ZStack(alignment: isOn ? .trailing : .leading) {
            Recess()
            LinearGradient(
                colors: [Heat.light(celsius, lift: 0.30), Heat.light(celsius).opacity(0.55)],
                startPoint: .top,
                endPoint: .bottom
            )
            .opacity(isOn ? 1 : 0)
            cap
                .fill(LinearGradient(colors: [Color(white: 0.96), Color(white: 0.68)], startPoint: .top, endPoint: .bottom))
                .overlay {
                    HStack(spacing: 2.5) {
                        ForEach(0..<3, id: \.self) { _ in
                            Color.black.opacity(0.32).frame(width: 1, height: 9)
                        }
                    }
                }
                .overlay(cap.strokeBorder(.white.opacity(0.8), lineWidth: 0.5))
                .frame(width: 24)
                .shadow(color: .black.opacity(0.7), radius: 2, y: 1)
                .padding(2.5)
        }
        .frame(width: 52, height: 26)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isOn)
    }
}
