// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import VaneCore

/// Fan speed on the left, what is going on on the right. Shared by the window and the menu bar panel.
struct Readouts: View {
    let controller: FanController
    let draftRPM: Double?
    var compact = false

    private var isOff: Bool { draftRPM == nil && controller.primaryRPM < 200 }
    private var hottest: ThermalSensor? {
        controller.sensors.max { $0.celsius < $1.celsius }
    }

    var body: some View {
        HStack(alignment: compact ? .lastTextBaseline : .center) {
            HStack(alignment: .firstTextBaseline, spacing: compact ? 5 : 8) {
                if isOff {
                    Text(controller.fans.count > 1 ? "Fans off" : "Fan off")
                        .font(.vane(compact ? 26 : 50))
                } else {
                    Text(rpmText(draftRPM ?? controller.primaryRPM))
                        .font(.vane(compact ? 28 : 50))
                        .monospacedDigit()
                    Text("rpm")
                        .font(.vane(compact ? 13 : 18))
                        .foregroundStyle(Skin.inkSecondary)
                }
            }
            .tracking(compact ? -0.4 : -1)
            Spacer(minLength: 16)
            VStack(alignment: .trailing, spacing: 1) {
                Text(draftRPM == nil ? controller.fanActivityLabel : "Release to hold this speed")
                    .font(.vane(compact ? 12 : 15, .semibold))
                    .monospacedDigit()
                ForEach(details, id: \.self) { line in
                    Text(line)
                        .font(.vane(compact ? 11 : 13))
                        .foregroundStyle(Skin.inkSecondary)
                }
            }
        }
        .foregroundStyle(Skin.ink)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        // Room for every line, so nothing below moves when one comes or goes.
        .frame(height: compact ? nil : 66)
        .accessibilityElement(children: .combine)
    }

    /// What matters most after the fan itself: why Vane chose this mode, what is hot, and which app is behind it.
    private var details: [String] {
        let automation = controller.activeAutomation?.label
        if compact { return [automation ?? hottestText] }
        if let automation { return [automation, hottestText] }
        guard let app = controller.busyApps.first, app.percent >= 50 else { return [hottestText] }
        return [hottestText, "\(app.name) is working hardest"]
    }

    private var hottestText: String {
        guard let hottest else { return "No temperature reading" }
        return "\(hottest.label) is hottest, \(controller.temperatureText)"
    }
}
