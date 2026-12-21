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
    @State private var inspected: TelemetrySample?
    @State private var showingCurveMenu = false

    private enum Pane: CaseIterable {
        case history, curve
        var title: String { self == .history ? "Last 90 seconds" : "Fan curve" }
    }

    private let margin: CGFloat = 24
    private let deck = DeckMetrics()
    private var isControlled: Bool {
        controller.mode != .auto || controller.cooldownSecondsRemaining > 0
    }

    var body: some View {
        VStack(spacing: 0) {
            titleBar

            Readouts(controller: controller, draftRPM: draftRPM)
                .padding(.horizontal, margin)
                .padding(.top, 18)
                .padding(.bottom, 20)

            vents

            KeyRow(controller: controller)

            // Two openings side by side; the gap between them is the metal body.
            HStack(spacing: 8) {
                SensorColumns(sensors: controller.sensors, unit: controller.temperatureUnit, deck: deck)
                    .frame(width: 262)
                detailPane
            }

            if let notice {
                Seam()
                noticeBar(notice)
            }
        }
        .frame(minWidth: 740, idealWidth: 800, maxWidth: .infinity, minHeight: 664, idealHeight: 700, maxHeight: .infinity)
        .background(Skin.body)
        .overlayPreferenceValue(CurveMenuAnchor.self) { anchor in
            if showingCurveMenu, let anchor {
                GeometryReader { geo in
                    let button = geo[anchor]
                    let size = CurveMenu.size
                    // A click anywhere else closes the menu.
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { showingCurveMenu = false }
                    CurveMenu(controller: controller) { showingCurveMenu = false }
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

    // MARK: - Vents

    private var vents: some View {
        VStack(spacing: 0) {
            ForEach(Array(controller.fans.enumerated()), id: \.element.id) { index, fan in
                VentView(
                    fan: fan,
                    isControlled: isControlled,
                    celsius: controller.primaryTemperature,
                    draftRPM: $draftRPM,
                    onCommit: { controller.setTargetRPM($0, forFan: index) }
                )
                .frame(minHeight: controller.fans.count > 1 ? 62 : 150)

                speedMarks(for: fan, index: index)
            }
        }
    }

    /// The ends and middle of the range. Each is also a shortcut to that speed.
    private func speedMarks(for fan: FanState, index: Int) -> some View {
        HStack {
            speedMark(fan, index: index, fraction: 0)
            Spacer()
            if controller.fans.count > 1 {
                Text("\(fan.label), \(rpmText(fan.currentRPM)) rpm")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Skin.ink)
            } else {
                speedMark(fan, index: index, fraction: 0.5)
            }
            Spacer()
            speedMark(fan, index: index, fraction: 1)
        }
        .padding(.horizontal, margin)
        .frame(height: 32)
    }

    private func speedMark(_ fan: FanState, index: Int, fraction: Double) -> some View {
        let rpm = fan.rpm(forFraction: fraction)
        return Button(rpmText(rpm)) {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            controller.setTargetRPM(rpm, forFan: index)
        }
        .buttonStyle(QuietButtonStyle())
        .monospacedDigit()
        .accessibilityLabel("Hold \(fan.label) at \(rpmText(rpm)) rpm")
        .help("Hold at \(rpmText(rpm)) rpm")
    }

    // MARK: - History and curve

    private var detailPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 18) {
                ForEach(Pane.allCases, id: \.self) { item in
                    Button(item.title) {
                        pane = item
                        showingCurveMenu = false
                    }
                        .buttonStyle(QuietButtonStyle(prominent: pane == item))
                        .accessibilityAddTraits(pane == item ? .isSelected : [])
                }
                Spacer()
                if pane == .history {
                    if let inspected {
                        Text("\(controller.temperatureUnit.format(inspected.maxTemp)) at \(rpmText(inspected.averageRPM)) rpm")
                            .font(.system(size: 12, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(Skin.ink)
                    }
                } else {
                    curveControls
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, margin)
            .frame(height: deck.header)

            switch pane {
            case .history:
                HistoryChartView(
                    samples: controller.history,
                    unit: controller.temperatureUnit,
                    maxRPM: controller.fans.map(\.maxRPM).max() ?? 6000,
                    deck: deck,
                    inspected: $inspected
                )
            case .curve:
                CurveEditorView(
                    points: controller.customCurve,
                    currentTemperature: controller.curveControlTemperature,
                    unit: controller.temperatureUnit,
                    deck: deck,
                    onUpdate: { controller.updateCurvePoint(id: $0, temperature: $1, fanFraction: $2) }
                )
            }
        }
    }

    @ViewBuilder
    private var curveControls: some View {
        if controller.mode != .custom || controller.isHoldingSpeed {
            Button("Use curve") { controller.select(.custom) }
                .buttonStyle(QuietButtonStyle(prominent: true))
                .help("Let this curve set the fan speed")
        }
        Button {
            showingCurveMenu.toggle()
        } label: {
            HStack(spacing: 5) {
                Text(controller.curveSensorSource == .peak ? "Follows hottest part" : "Follows \(controller.curveSensorSource.title)")
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .rotationEffect(.degrees(showingCurveMenu ? 180 : 0))
            }
        }
        .buttonStyle(QuietButtonStyle())
        .fixedSize()
        .anchorPreference(key: CurveMenuAnchor.self, value: .bounds) { $0 }
        .help("Choose which temperature the curve follows")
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
        .font(.system(size: 12))
        .padding(.horizontal, margin)
        .padding(.vertical, 10)
    }
}
