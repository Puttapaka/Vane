// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import AppKit
import VaneCore

struct MainWindowView: View {
    @Bindable var controller: FanController
    let onOpenSettings: () -> Void

    @State private var pane: Pane = .history
    @State private var draftRPM: Double?
    @State private var inspected: RibbonPoint?
    @State private var openMenu: Menu?

    private enum Pane: CaseIterable {
        case history, day, apps, curve
        var title: String {
            switch self {
            case .history: "Now"
            case .day: "Today"
            case .apps: "Busy apps"
            case .curve: "Fan curve"
            }
        }
    }

    private enum Menu { case curves, source }

    private let margin: CGFloat = 28

    var body: some View {
        VStack(spacing: 0) {
            titleBar

            Readouts(controller: controller, draftRPM: draftRPM)
                .padding(.horizontal, margin)
                .padding(.top, 8)
                .padding(.bottom, 16)

            TunnelView(controller: controller, draftRPM: $draftRPM)
                .frame(minHeight: 260)

            detailPane

            ModeBar(controller: controller)

            if let notice {
                noticeBar(notice)
            }
        }
        .frame(minWidth: 740, idealWidth: 820, maxWidth: .infinity, minHeight: 664, idealHeight: 720, maxHeight: .infinity)
        .background(Skin.body)
        .overlayPreferenceValue(CurveMenuAnchor.self) { anchor in
            if let openMenu, let anchor {
                GeometryReader { geo in
                    let button = geo[anchor]
                    let size = openMenu == .source ? CurveMenu.size : SavedCurvesMenu.size(for: controller)
                    // A click anywhere else closes the menu.
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { self.openMenu = nil }
                    Group {
                        if openMenu == .source {
                            CurveMenu(controller: controller) { self.openMenu = nil }
                        } else {
                            SavedCurvesMenu(controller: controller) { self.openMenu = nil }
                        }
                    }
                        .offset(
                            x: min(button.maxX, geo.size.width - 12) - size.width,
                            y: min(button.maxY + 4, geo.size.height - 8 - size.height)
                        )
                }
            }
        }
        .ignoresSafeArea()
        .onChange(of: controller.mode) { _, mode in
            if mode == .custom, !controller.isHoldingSpeed { pane = .curve }
        }
    }

    // MARK: - Title bar

    private var titleBar: some View {
        HStack {
            Spacer()
            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 14))
                    .frame(width: 28, height: 20)
            }
            .buttonStyle(QuietButtonStyle())
            .accessibilityLabel("Settings")
            .help("Settings (⌘,)")
        }
        .padding(.trailing, 2) // Centres the gear 16pt from the edge, mirroring the close button.
        .frame(height: 28)
    }

    // MARK: - History and curve

    private var detailPane: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 18) {
                ForEach(Pane.allCases, id: \.self) { item in
                    Button(item.title) {
                        pane = item
                        openMenu = nil
                    }
                    .buttonStyle(QuietButtonStyle(prominent: pane == item))
                    .accessibilityAddTraits(pane == item ? .isSelected : [])
                }
                Spacer()
                switch pane {
                case .history, .day:
                    if let inspected {
                        Text(describe(inspected))
                            .font(.vane(13, .semibold))
                            .monospacedDigit()
                            .foregroundStyle(Skin.ink)
                            .lineLimit(1)
                    }
                case .apps:
                    Text("100% is one processor core")
                        .font(.vane(12))
                        .foregroundStyle(Skin.inkSecondary)
                case .curve:
                    curveControls
                }
            }
            .frame(height: 28)

            switch pane {
            case .history:
                HistoryRibbon.recent(controller.history, maxRPM: maxRPM, inspected: $inspected)
                    .frame(height: 92)
            case .day:
                if controller.day.count > 1 {
                    HistoryRibbon.day(controller.day, maxRPM: maxRPM, inspected: $inspected)
                        .frame(height: 92)
                } else {
                    Text("Your day fills in minute by minute while Vane is open.")
                        .font(.vane(13))
                        .foregroundStyle(Skin.inkSecondary)
                        .frame(height: 92)
                }
            case .apps:
                BusyAppsView(apps: controller.busyApps)
                    .frame(height: 92)
            case .curve:
                CurveEditorView(
                    points: controller.customCurve,
                    currentTemperature: controller.hasTemperatures ? controller.curveControlTemperature : nil,
                    unit: controller.temperatureUnit,
                    onUpdate: { controller.updateCurvePoint(id: $0, temperature: $1, fanFraction: $2) }
                )
                .frame(height: 92)
            }
        }
        .padding(.horizontal, margin)
        .padding(.top, 10)
        .padding(.bottom, 12)
    }

    private var maxRPM: Double { controller.fans.map(\.maxRPM).max() ?? 6000 }

    private func describe(_ point: RibbonPoint) -> String {
        let reading = "\(controller.temperatureUnit.format(point.celsius, decimals: 0)) at \(rpmText(point.rpm)) rpm"
        guard pane == .day else { return reading }
        let time = point.date.formatted(date: .omitted, time: .shortened)
        return "\(time): \(reading)" + (point.app.map { ", mostly \($0)" } ?? "")
    }

    private func menuButton(_ title: String, _ menu: Menu, help: String) -> some View {
        Button {
            openMenu = openMenu == menu ? nil : menu
        } label: {
            HStack(spacing: 5) {
                Text(title)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .rotationEffect(.degrees(openMenu == menu ? 180 : 0))
            }
        }
        .buttonStyle(QuietButtonStyle())
        .fixedSize()
        .anchorPreference(key: CurveMenuAnchor.self, value: .bounds) { openMenu == menu ? $0 : nil }
        .help(help)
    }

    @ViewBuilder
    private var curveControls: some View {
        if controller.canUse(.custom), controller.mode != .custom || controller.isHoldingSpeed {
            Button("Use curve") { controller.select(.custom) }
                .buttonStyle(QuietButtonStyle(prominent: true))
                .help("Let this curve set the fan speed")
        }
        menuButton(
            controller.curves.first { $0.id == controller.activeCurveID }?.name ?? "Curves",
            .curves,
            help: "Choose, name or add a curve"
        )
        menuButton(
            controller.curveSensorSource == .peak ? "Follows hottest" : "Follows \(controller.curveSensorSource.title)",
            .source,
            help: "Choose which temperature the curve follows"
        )
    }

    // MARK: - Notices

    /// Shown only when there is something to know or do.
    private var notice: (icon: String, text: String)? {
        if let error = controller.lastErrorMessage {
            return ("exclamationmark.triangle.fill", error)
        }
        if let safety = controller.safetyTriggeredMessage {
            return ("thermometer.high", safety)
        }
        if controller.hardwareStatus.isSimulated {
            return ("info.circle", "No fan found on this Mac. These are sample readings.")
        }
        if !controller.hasTemperatures {
            return ("thermometer.medium.slash", "Vane can’t read this Mac’s temperatures. Silent, Custom and heat protection are off, so Auto is the safest choice.")
        }
        if !controller.isPasswordlessEnabled {
            return ("lock", "macOS will ask for your password once, the first time you change the speed.")
        }
        return nil
    }

    private func noticeBar(_ notice: (icon: String, text: String)) -> some View {
        HStack(spacing: 8) {
            Image(systemName: notice.icon)
                .foregroundStyle(Skin.inkSecondary)
                .accessibilityHidden(true)
            Text(notice.text)
                .foregroundStyle(Skin.ink)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .font(.vane(13))
        .padding(.horizontal, margin)
        .padding(.vertical, 10)
    }
}
