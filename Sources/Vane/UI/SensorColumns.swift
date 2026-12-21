// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import VaneCore

/// One lit column per part. All share a 20° to 100° scale, so heights compare directly.
struct SensorColumns: View {
    let sensors: [ThermalSensor]
    let unit: TemperatureUnit
    let deck: DeckMetrics

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            Recess()
                .frame(height: deck.well)
                .padding(.top, deck.header)

            HStack(spacing: 0) {
                ForEach(sensors) { sensor in
                    VStack(spacing: 0) {
                        Text(unit.format(sensor.celsius, decimals: 0))
                            .font(.reading(17))
                            .foregroundStyle(Skin.ink)
                            .contentTransition(.numericText(value: sensor.celsius))
                            .animation(Motion.numeric, value: Int(sensor.celsius.rounded()))
                            .frame(height: deck.header)
                        LightColumn(celsius: sensor.celsius)
                            .animation(reduceMotion ? nil : Motion.mechanical, value: sensor.celsius)
                            .frame(height: deck.well)
                        Text(sensor.label)
                            .font(.system(size: 12))
                            .foregroundStyle(Skin.inkSecondary)
                            .frame(height: deck.footer)
                    }
                    .lineLimit(1)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                    .help("\(sensor.label): \(unit.format(sensor.celsius))")
                }
            }
            .padding(.horizontal, 14)
        }
    }
}

private struct LightColumn: View, Animatable {
    var celsius: Double

    nonisolated var animatableData: Double {
        get { celsius }
        set { celsius = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let slot: CGFloat = 26
            let x = ((size.width - slot) / 2).rounded()
            let top: CGFloat = 12
            let floor = size.height - 8
            let fraction = max(0.02, min(1, (celsius - 20) / 80))
            let level = floor - CGFloat(fraction) * (floor - top)

            // Glow thrown on the walls of the opening.
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: 6))
                layer.fill(
                    Path(CGRect(x: x - 2, y: level, width: slot + 4, height: floor - level)),
                    with: .color(Heat.light(celsius).opacity(0.45))
                )
            }
            context.fill(Path(CGRect(x: x, y: top, width: slot, height: floor - top)), with: .color(.black.opacity(0.55)))
            context.drawLight(x: x, width: slot, level: level, floor: floor, celsius: celsius)

            // Graduations every 20 degrees, etched across the slot.
            for mark in 1..<4 {
                let y = (floor - CGFloat(mark) / 4 * (floor - top)).rounded()
                context.fill(Path(CGRect(x: x, y: y, width: slot, height: 1)), with: .color(.black.opacity(0.45)))
            }
            context.drawFin(x: x - 3, width: 3, top: top, floor: floor)
            context.drawFin(x: x + slot, width: 3, top: top, floor: floor)
        }
    }
}
