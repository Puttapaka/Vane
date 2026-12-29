// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import AppKit
import VaneCore

/// The window: what the fan is doing and its modes on the left, the Mac or one of the other pages beside them.
struct MainWindowView: View {
    @Bindable var controller: FanController
    let onOpenSettings: () -> Void

    static let idealSize = CGSize(width: 1000, height: 720)
    static let minSize = CGSize(width: 860, height: 640)

    @State private var page: Page = .mac
    @State private var draftRPM: Double?
    @State private var inspected: RibbonPoint?
    @State private var openMenu: Menu?
    /// The Mac comes apart once, when the window opens.
    @State private var lift = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Page: CaseIterable {
        case mac, curve, today, apps
        var title: String {
            switch self {
            case .mac: "Your Mac"
            case .curve: "Fan curve"
            case .today: "Today"
            case .apps: "Busy apps"
            }
        }
    }

    private enum Menu { case curves, source }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let notice { noticeBar(notice) }
        }
        .frame(
            minWidth: Self.minSize.width, idealWidth: Self.idealSize.width, maxWidth: .infinity,
            minHeight: Self.minSize.height, idealHeight: Self.idealSize.height, maxHeight: .infinity
        )
        .background(Skin.studio)
        .overlayPreferenceValue(CurveMenuAnchor.self) { anchor in menu(at: anchor) }
        .ignoresSafeArea()
        .onChange(of: controller.mode) { _, mode in
            if mode == .custom, !controller.isHoldingSpeed { page = .curve }
        }
        .onAppear {
            guard lift == 0 else { return }
            withAnimation(reduceMotion ? nil : Motion.open) { lift = 1 }
        }
    }

    // MARK: - Left side

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(draftRPM == nil ? controller.fanActivityLabel : "Release to hold this speed")
                    // Steps back when another page has its own title.
                    .font(.vane(page == .mac ? 23 : 16, page == .mac ? .bold : .semibold))
                    .tracking(page == .mac ? -0.4 : 0)
                    .monospacedDigit()
                    .foregroundStyle(Skin.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let automation = controller.activeAutomation {
                    Text(automation.label)
                        .font(.vane(13))
                        .foregroundStyle(Skin.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: page == .mac ? 206 : 166, alignment: .leading)
            .padding(.leading, 16)
            // Room for the longest sentence, so the modes below never move.
            .frame(height: 128, alignment: .topLeading)

            ModeList(controller: controller)
                .frame(width: 148)

            Spacer(minLength: 12)

            ForEach(Page.allCases, id: \.self) { item in
                Button(item.title) {
                    page = item
                    openMenu = nil
                }
                .buttonStyle(QuietButtonStyle(prominent: page == item, size: 15, inset: 7))
                .accessibilityAddTraits(page == item ? .isSelected : [])
            }
            .padding(.leading, 16)
            Button("Settings", action: onOpenSettings)
                .buttonStyle(QuietButtonStyle(size: 15, inset: 7))
                .padding(.leading, 16)
                .help("Settings (⌘,)")
        }
        .padding(.leading, 16)
        .padding(.top, 58)
        .padding(.bottom, 18)
        .frame(width: 214, alignment: .leading)
    }

    // MARK: - Pages

    @ViewBuilder
    private var content: some View {
        switch page {
        case .mac:
            MacStage(controller: controller, draftRPM: $draftRPM, lift: lift) { page = .apps }
        case .curve:
            sheet {
                curveControls
            } body: {
                CurveEditorView(
                    points: controller.customCurve,
                    currentTemperature: controller.hasTemperatures ? controller.curveControlTemperature : nil,
                    // The trail is of the hottest part, so it only belongs here when the curve follows that.
                    trail: controller.curveSensorSource == .peak ? controller.history : [],
                    unit: controller.temperatureUnit,
                    onUpdate: { controller.updateCurvePoint(id: $0, temperature: $1, fanFraction: $2) }
                )
                Text("Drag a point to choose how fast the fan runs at that temperature. 0% is the fan’s slowest speed."
                    + (controller.curveSensorSource == .peak ? " The dotted line is where your Mac has just been." : ""))
                    .font(.vane(13))
                    .foregroundStyle(Skin.inkSecondary)
                    .padding(.top, 10)
            }
        case .today:
            sheet {
                if let inspected {
                    Text(describe(inspected))
                        .font(.vane(14, .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Skin.ink)
                        .lineLimit(1)
                }
            } body: {
                if controller.day.count > 1 {
                    HistoryRibbon.day(controller.day, maxRPM: maxRPM, inspected: $inspected)
                } else {
                    Text("Your day fills in minute by minute while Vane is open.")
                        .font(.vane(14))
                        .foregroundStyle(Skin.inkSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Text("Last 90 seconds")
                    .font(.vane(17, .bold))
                    .foregroundStyle(Skin.ink)
                    .padding(.top, 26)
                    .padding(.bottom, 8)
                HistoryRibbon.recent(controller.history, maxRPM: maxRPM, inspected: $inspected)
                    .frame(maxHeight: 130)
                Text("Thicker is faster. Warmer colour is hotter.")
                    .font(.vane(13))
                    .foregroundStyle(Skin.inkSecondary)
                    .padding(.top, 12)
            }
        case .apps:
            sheet {
                EmptyView()
            } body: {
                BusyAppsView(apps: controller.busyApps)
                Text("100% is one processor core, so a busy app can go above it.")
                    .font(.vane(13))
                    .foregroundStyle(Skin.inkSecondary)
            }
        }
    }

    private func sheet(@ViewBuilder controls: () -> some View, @ViewBuilder body: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                Text(page.title)
                    .font(.vane(24, .bold))
                    .tracking(-0.4)
                    .foregroundStyle(Skin.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                controls()
            }
            .frame(height: 30)
            .padding(.bottom, 20)
            body()
        }
        .padding(.leading, 18)
        .padding(.trailing, 36)
        .padding(.top, 57)
        .padding(.bottom, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var maxRPM: Double { controller.fans.map(\.maxRPM).max() ?? 6000 }

    private func describe(_ point: RibbonPoint) -> String {
        let reading = "\(controller.temperatureUnit.format(point.celsius, decimals: 0)) at \(rpmText(point.rpm)) rpm"
        let time = point.date.formatted(date: .omitted, time: .shortened)
        return "\(time): \(reading)" + (point.app.map { ", mostly \($0)" } ?? "")
    }

    // MARK: - Curve controls

    @ViewBuilder
    private func menu(at anchor: Anchor<CGRect>?) -> some View {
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
        .buttonStyle(QuietButtonStyle(size: 14))
        .fixedSize()
        .anchorPreference(key: CurveMenuAnchor.self, value: .bounds) { openMenu == menu ? $0 : nil }
        .help(help)
    }

    @ViewBuilder
    private var curveControls: some View {
        if controller.canUse(.custom), controller.mode != .custom || controller.isHoldingSpeed {
            Button { controller.select(.custom) } label: {
                Text("Use curve").font(.vane(13, .semibold)).padding(.horizontal, 12).frame(height: 28)
            }
            .buttonStyle(ChipStyle(selected: true))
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
            Image(systemName: notice.icon).accessibilityHidden(true)
            Text(notice.text).lineLimit(2)
            Spacer(minLength: 0)
        }
        .font(.vane(13))
        .foregroundStyle(Skin.ink)
        .padding(.horizontal, 32)
        .padding(.vertical, 11)
        .background(Skin.ink.opacity(0.07))
    }
}
