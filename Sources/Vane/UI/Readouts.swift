// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import VaneCore

/// Fan speed on the left, hottest part on the right. Shared by the window and the menu bar panel.
struct Readouts: View {
    let controller: FanController
    let draftRPM: Double?
    var compact = false

    private var size: CGFloat { compact ? 26 : 46 }
    private var isOff: Bool { draftRPM == nil && controller.primaryRPM < 200 }
    private var hottest: ThermalSensor? {
        controller.sensors.max { $0.celsius < $1.celsius }
    }

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: compact ? 0 : 2) {
                HStack(alignment: .firstTextBaseline, spacing: compact ? 5 : 8) {
                    if isOff {
                        Text(controller.fans.count > 1 ? "Fans off" : "Fan off")
                            .font(.reading(size))
                    } else {
                        Text(rpmText(draftRPM ?? controller.primaryRPM))
                            .font(.reading(size))
                            .contentTransition(.numericText(value: draftRPM ?? controller.primaryRPM))
                            .animation(draftRPM == nil ? Motion.numeric : nil, value: Int(controller.primaryRPM))
                        Text("rpm")
                            .font(.system(size: compact ? 12 : 16, weight: .medium))
                            .foregroundStyle(Skin.inkSecondary)
                    }
                }
                caption(draftRPM == nil ? controller.fanActivityLabel : "Release to hold this speed")
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: compact ? 0 : 2) {
                Text(controller.temperatureUnit.format(controller.primaryTemperature, decimals: 0))
                    .font(.reading(size))
                    .contentTransition(.numericText(value: controller.primaryTemperature))
                    .animation(Motion.numeric, value: Int(controller.primaryTemperature.rounded()))
                if let hottest {
                    caption(compact ? hottest.label : "\(hottest.label) is hottest")
                }
            }
        }
        .foregroundStyle(Skin.ink)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: compact ? 11 : 13))
            .monospacedDigit()
            .foregroundStyle(Skin.inkSecondary)
    }
}
