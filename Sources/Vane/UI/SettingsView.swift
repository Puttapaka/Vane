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
    @AppStorage(HeatAlerts.key) private var heatAlerts = false
    @State private var alertsRefused = false
    @State private var page: Page = .general
    private var celsius: Double { controller.primaryTemperature }

    enum Page: String, CaseIterable {
        case general, automatic, fan
        var title: String {
            switch self {
            case .general: "General"
            case .automatic: "Automatic"
            case .fan: "Fan"
            }
        }
    }

    init(controller: FanController, page: Page = .general) {
        self.controller = controller
        _page = State(initialValue: page)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                Text("Settings")
                    .font(.vane(32))
                    .foregroundStyle(Skin.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                ForEach(Page.allCases, id: \.self) { item in
                    Button(item.title) { page = item }
                        .buttonStyle(QuietButtonStyle(prominent: page == item))
                        .accessibilityAddTraits(page == item ? .isSelected : [])
                }
            }
            .padding(.horizontal, margin)
            .padding(.top, 4)
            .padding(.bottom, 14)

            // One size for every page, so the window stays put. A long list of apps scrolls.
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch page {
                    case .general: general
                    case .automatic: automatic
                    case .fan: fan
                    }
                    if let error = controller.lastErrorMessage {
                        divider
                        note(error, "exclamationmark.triangle.fill")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 10)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: 470)

            divider
            CreditFooter()
        }
        .padding(.bottom, 10)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .background(Skin.body.ignoresSafeArea())
    }

    // MARK: - Pages

    @ViewBuilder
    private var general: some View {
        heading("Show in the menu bar")
        menuBarKeys
        HStack {
            rowLabel("Temperatures in", detail: nil)
            Spacer()
            unitKeys
        }
        .padding(.horizontal, margin)
        .frame(minHeight: 48)
        .padding(.top, 10)
        divider
        row(
            "Open at login",
            isOn: Binding(
                get: { controller.launchAtLoginEnabled },
                set: { controller.toggleLaunchAtLogin($0) }
            )
        )
        divider
        row("Hide the Dock icon", isOn: $controller.hideDockIcon)
        divider
        row("Show air moving", detail: "Only while you’re using the window", isOn: $movingAir)
    }

    @ViewBuilder
    private var automatic: some View {
        if !controller.canAutomate {
            note("App modes and quiet hours need fan access. You can allow it under Fan.", "lock")
        }
        heading("When an app is open")
        AppRulesSection(controller: controller, margin: margin)
        divider
        row("Quiet hours", detail: "Uses Silent. An open app above comes first.", isOn: $controller.quietHours.isOn)
        if controller.quietHours.isOn {
            HStack(spacing: 10) {
                Text("From")
                TimeStepper(label: "Quiet hours start", minute: $controller.quietHours.start)
                Text("to")
                TimeStepper(label: "Quiet hours end", minute: $controller.quietHours.end)
            }
            .font(.vane(13))
            .foregroundStyle(Skin.inkSecondary)
            .padding(.horizontal, margin)
            .padding(.bottom, 12)
        }

        heading("Hand the fan back to macOS")
            .padding(.top, 10)
        row(
            "When it gets too hot",
            detail: "At \(controller.temperatureUnit.format(92, decimals: 0)), if you’re in Silent or Custom",
            isOn: $controller.autoSafetyOverride
        )
        if controller.autoSafetyOverride && HeatAlerts.isAvailable {
            divider
            row(
                "Tell me when that happens",
                detail: alertsRefused ? "Allow notifications for Vane in System Settings first" : "Shows a notification",
                isOn: Binding(get: { heatAlerts }, set: setAlerts)
            )
        }
        divider
        row("On battery power", detail: "You can choose another mode until you reconnect power.", isOn: $controller.autoOnBattery)
        divider
        row("When Vane quits", isOn: $controller.restoreAutoOnQuit)
    }

    @ViewBuilder
    private var fan: some View {
        if !controller.hardwareStatus.isSimulated {
            fanAccess
            divider
        }
        HStack(spacing: 8) {
            rowLabel("Check the \(controller.fans.count > 1 ? "fans" : "fan")", detail: checkDetail)
            Spacer()
            if controller.fanCheck == nil {
                accessKey("Check", label: "Check the fan", action: controller.startFanCheck)
            } else {
                accessKey("Stop", label: "Stop the fan check", action: controller.stopFanCheck)
            }
        }
        .padding(.horizontal, margin)
        .padding(.vertical, 10)
        if controller.fanCheck == nil, let result = controller.lastFanCheck {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(result.readings.enumerated()), id: \.offset) { _, reading in
                    HStack {
                        Text(result.readings.contains { $0.fan != reading.fan } ? "\(reading.fan), asked for \(rpmText(reading.asked))" : "Asked for \(rpmText(reading.asked))")
                        Spacer()
                        Text("reached \(rpmText(reading.reached)) rpm")
                            .fontWeight(reading.isGood ? .medium : .bold)
                            .foregroundStyle(reading.isGood ? Skin.inkSecondary : Skin.ink)
                    }
                }
            }
            .font(.vane(12))
            .monospacedDigit()
            .foregroundStyle(Skin.inkSecondary)
            .padding(.horizontal, margin)
            .padding(.bottom, 12)
        }
    }

    private var checkDetail: String {
        if let check = controller.fanCheck {
            return "Step \(check.step + 1) of \(FanCheck.steps.count), \(rpmText(controller.primaryRPM)) rpm"
        }
        guard let result = controller.lastFanCheck else { return "Runs it at three speeds, for up to 45 seconds" }
        return "\(result.summary)\nChecked \(result.date.formatted(date: .abbreviated, time: .shortened))"
    }

    private func setAlerts(_ on: Bool) {
        guard on else {
            heatAlerts = false
            return
        }
        Task {
            heatAlerts = await HeatAlerts.shared.allow()
            alertsRefused = !heatAlerts
        }
    }

    private var divider: some View {
        Divider().overlay(Skin.line).padding(.horizontal, margin)
    }

    private func note(_ text: String, _ symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.vane(12))
            .foregroundStyle(Skin.ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, margin)
            .padding(.vertical, 12)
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
                    .fixedSize(horizontal: false, vertical: true)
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
struct ChipStyle: ButtonStyle {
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
