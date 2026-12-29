// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import VaneCore

/// Menu bar panel: the fan, its air and the chip up close, with the speed and the modes.
struct PopoverView: View {
    let controller: FanController
    let onOpenMainWindow: () -> Void
    let onQuit: () -> Void

    private static let width: CGFloat = 340
    /// The top two layers, without the battery and case.
    private static let crop = CGRect(x: 172, y: 78, width: 430, height: 376)

    /// Taller when there are curves to switch between, or a second fan to set.
    static func size(for controller: FanController) -> CGSize {
        CGSize(width: width, height: 478 + (controller.curves.count > 1 ? 38 : 0))
    }

    @State private var draftRPM: Double?

    private var isOff: Bool { draftRPM == nil && controller.primaryRPM < Airflow.stoppedBelow }

    var body: some View {
        VStack(spacing: 0) {
            picture
            if let fan = controller.fans.first {
                SpeedSlider(
                    fan: fan,
                    isControlled: controller.mode != .auto || controller.isCoolingDown,
                    onDrag: { draftRPM = $0 },
                    onCommit: { controller.setTargetRPM($0, forFan: nil) },
                    onEnd: { draftRPM = nil }
                )
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            }
            ModeList(controller: controller, isColumn: false)
                .padding(.horizontal, 12)
            if controller.curves.count > 1 { curves }
            HStack {
                Button("Open Vane", action: onOpenMainWindow)
                    .buttonStyle(QuietButtonStyle(prominent: true))
                Spacer()
                Button("Quit", action: onQuit)
                    .buttonStyle(QuietButtonStyle())
            }
            .padding(.horizontal, 20)
            .frame(maxHeight: .infinity)
        }
        .frame(width: Self.width, height: Self.size(for: controller).height)
        .background(Skin.studio.ignoresSafeArea())
    }

    private var picture: some View {
        let scale = Self.width / Self.crop.width
        return MacScene(controller: controller, crop: Self.crop, scale: scale, showsCase: false)
            .clipped()
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(isOff ? (controller.fans.count > 1 ? "Fans off" : "Fan off") : rpmText(draftRPM ?? controller.primaryRPM))
                            .font(.vane(28, .bold))
                            .tracking(-0.6)
                            .monospacedDigit()
                        if !isOff { Text("rpm").font(.vane(14)) }
                    }
                    Text("Chip \(controller.chipTemperature.map { controller.temperatureUnit.format($0, decimals: 0) } ?? "–")")
                        .font(.vane(14))
                        .monospacedDigit()
                }
                .foregroundStyle(Skin.ink)
                .accessibilityElement(children: .combine)
                .padding(.leading, 20)
                .padding(.top, 14)
            }
            .overlay(alignment: .bottomTrailing) {
                Text(controller.activeAutomation?.label ?? controller.fanActivityLabel)
                    .font(.vane(12))
                    .monospacedDigit()
                    .foregroundStyle(Skin.inkSecondary)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)
                    .frame(maxWidth: 150, alignment: .trailing)
                    .padding(.trailing, 20)
                    .padding(.bottom, 6)
            }
    }

    private var curves: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(controller.curves) { curve in
                    let selected = controller.mode == .custom && !controller.isCoolingDown && !controller.isHoldingSpeed
                        && curve.id == controller.activeCurveID
                    Button { controller.useCurve(curve.id) } label: {
                        Text(curve.name)
                            .font(.vane(12, .semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                    }
                    .buttonStyle(ChipStyle(selected: selected))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .disabled(!controller.canUse(.custom))
                }
            }
            .padding(.horizontal, 20)
        }
        .frame(height: 38)
    }
}
