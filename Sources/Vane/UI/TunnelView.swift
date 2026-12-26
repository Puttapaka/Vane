// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import AppKit
import VaneCore

/// Vane's main view and main control: air moving through the Mac.
///
/// - The intake on the left opens to the speed that was asked for. Drag it.
/// - The width of the stream follows the speed the fan has actually reached.
/// - The board, chips and battery are drawn where the air meets them. Air goes around each part, through its fins
///   and between the battery cells, and takes on its temperature.
/// - With the fan off the intake is shut and warm air rises from the parts.
struct TunnelView: View {
    let controller: FanController
    /// The menu bar panel shows a smaller tunnel, with one intake for every fan.
    var compact = false
    /// Speed under the pointer during a drag, shared so the readout can follow it.
    @Binding var draftRPM: Double?

    @AppStorage("vane.movingAir") private var movingAir = true
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activeState
    @State private var draggedFan: Int?

    private var fans: [FanState] { compact ? Array(controller.fans.prefix(1)) : controller.fans }
    private var isRunning: Bool { controller.primaryRPM >= 200 }

    var body: some View {
        GeometryReader { geo in
            let layout = BoardLayout(size: geo.size, sensors: controller.sensors.map(\.id), compact: compact)
            let celsius = Dictionary(controller.sensors.map { ($0.id, $0.celsius.rounded()) }, uniquingKeysWith: { $1 })
            // Rounded to what the eye can see, so sensor jitter does not redraw the air.
            let speeds = fans.map { ($0.currentFraction * 40).rounded() / 40 }

            ZStack(alignment: .topLeading) {
                Skin.tunnel
                BoardView(layout: layout).equatable()

                AirView(
                    speeds: .init(values: speeds),
                    running: isRunning ? 1 : 0,
                    parts: layout.obstacles(celsius: celsius),
                    stillParts: layout.stillObstacles(celsius: celsius),
                    isDark: colorScheme == .dark,
                    scale: max(0.6, min(1.5, layout.unit)),
                    isMoving: movingAir && !reduceMotion && activeState != .inactive
                )
                .animation(reduceMotion ? nil : Motion.settle, value: speeds)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.9), value: isRunning)

                HardwareView(layout: layout, batteryCelsius: celsius["battery"] ?? 0).equatable()
                ForEach(layout.chips) { chip in
                    if let sensor = controller.sensors.first(where: { $0.id == chip.id }) {
                        PartView(sensor: sensor, temperatureUnit: controller.temperatureUnit, layout: layout, size: chip.frame.size)
                            .offset(x: chip.frame.minX, y: chip.frame.minY)
                    }
                }

                ForEach(Array(fans.enumerated()), id: \.element.id) { index, fan in
                    let height = geo.size.height / CGFloat(max(1, fans.count))
                    IntakeView(
                        fan: fan,
                        speed: requestedSpeed(fan),
                        isShut: !isRunning && !isControlled && draggedFan != index,
                        showsLabel: fans.count > 1,
                        compact: compact,
                        onDrag: { rpm in
                            draggedFan = index
                            draftRPM = rpm
                        },
                        onCommit: { rpm in
                            controller.setTargetRPM(rpm, forFan: compact ? nil : index)
                        },
                        onEnd: {
                            draggedFan = nil
                            draftRPM = nil
                        }
                    )
                    .frame(height: height)
                    .offset(y: height * CGFloat(index))
                }

                if !controller.hasTemperatures {
                    Text("No temperatures")
                        .font(.vane(13))
                        .foregroundStyle(Skin.inkSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Skin.tunnel)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .clipped()
        .overlay(alignment: .top) { Skin.frame.frame(height: 1.5) }
        .overlay(alignment: .bottom) { Skin.frame.frame(height: compact ? 0 : 1.5) }
    }

    private var isControlled: Bool {
        controller.mode != .auto || controller.cooldownSecondsRemaining > 0
    }

    private func requestedSpeed(_ fan: FanState) -> Double {
        isControlled ? fan.targetFraction : fan.currentFraction
    }
}

/// One part of the Mac with its reading, coloured by its temperature.
private struct PartView: View {
    let sensor: ThermalSensor
    let temperatureUnit: TemperatureUnit
    let layout: BoardLayout
    let size: CGSize

    var body: some View {
        let celsius = sensor.celsius.rounded()
        let unit = layout.unit
        // Room around the part for its side and shadow.
        let spare = 18 * unit
        ZStack {
            Canvas { context, _ in
                let frame = CGRect(origin: CGPoint(x: spare, y: spare), size: size)
                let corner = layout.corner(sensor.id)
                if sensor.id == "battery" {
                    PartArt.cell(frame, corner: corner, unit: unit, celsius: celsius, in: &context)
                } else {
                    PartArt.chip(sensor.id, frame, corner: corner, unit: unit, celsius: celsius, in: &context)
                }
            }
            .frame(width: size.width + spare * 2, height: size.height + spare * 2)

            VStack(spacing: -3 * unit) {
                Text(temperatureUnit.format(sensor.celsius, decimals: 0))
                    .font(.vane((sensor.id == "cpu" ? 34 : 27) * unit, .semibold))
                    .monospacedDigit()
                    // The degree sign hangs, so the digits look centred.
                    .offset(x: 3 * unit)
                if !layout.compact {
                    Text(sensor.id == "soc" ? ChipInfo.current.name.map { "\($0) SoC" } ?? sensor.label : sensor.label)
                        .font(.vane(max(11, 12.5 * unit), .semibold))
                }
            }
            .foregroundStyle(Heat.ink(on: celsius))
            .lineLimit(1)
            .fixedSize()
        }
        .frame(width: size.width, height: size.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(sensor.label)
        .accessibilityValue(temperatureUnit.format(sensor.celsius))
        .help("\(sensor.label): \(temperatureUnit.format(sensor.celsius))")
    }
}

/// Two shutters on the left wall. The gap between them is the speed.
private struct IntakeView: View {
    let fan: FanState
    let speed: Double
    let isShut: Bool
    let showsLabel: Bool
    let compact: Bool
    let onDrag: (Double) -> Void
    let onCommit: (Double) -> Void
    let onEnd: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @State private var dragSpeed: Double?
    @GestureState private var isDragging = false
    @State private var lastDetent = -1
    @State private var scrollTotal: CGFloat = 0
    @State private var cursorPushed = false

    private var thickness: CGFloat { compact ? 10 : 15 }
    private var grab: CGFloat { compact ? 44 : 72 }

    var body: some View {
        GeometryReader { geo in
            let half = geo.size.height / 2
            let shown = dragSpeed ?? speed
            let gap = half * (isShut && dragSpeed == nil ? 0 : Airflow.gap(forSpeed: shown))

            ZStack(alignment: .topLeading) {
                Skin.shutter
                    .frame(width: thickness, height: max(0, half - gap))
                Skin.shutter
                    .frame(width: thickness, height: max(0, half - gap))
                    .offset(y: half + gap)

                // Kept whole at both extremes: side by side when shut, inside the walls when wide open.
                tab.offset(y: max(5, half - gap - (gap < 9 ? tabHeight + 1 : tabHeight / 2)))
                tab.offset(y: min(half * 2 - tabHeight - 5, half + gap - (gap < 9 ? -1 : tabHeight / 2)))

                if showsLabel {
                    Text("\(fan.label)  \(rpmText(fan.currentRPM))")
                        .font(.vane(12, .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Skin.ink)
                        .padding(.horizontal, 6)
                        .background(Skin.tunnel.opacity(0.85))
                        .offset(x: tabWidth + 6, y: 6)
                        .accessibilityHidden(true)
                }

                if let dragSpeed, !compact {
                    Text("\(rpmText(fan.rpm(forFraction: dragSpeed))) rpm")
                        .font(.vane(13, .bold))
                        .monospacedDigit()
                        .foregroundStyle(Skin.onFrame)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Skin.frame, in: RoundedRectangle(cornerRadius: 4))
                        .offset(x: 56, y: half - 13)
                        .allowsHitTesting(false)
                }
            }
            .animation(dragSpeed != nil || reduceMotion ? nil : Motion.settle, value: gap)
            .overlay(alignment: .leading) {
                ZStack {
                    Color.clear.contentShape(Rectangle())
                    ScrollWheelObserver { delta in
                        scrollTotal += delta
                        guard abs(scrollTotal) >= 4 else { return }
                        let step = scrollTotal > 0 ? 0.025 : -0.025
                        scrollTotal = 0
                        nudge(step)
                    }
                }
                .frame(width: grab)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($isDragging) { _, state, _ in state = true }
                        .onChanged { value in
                            let next = speed(at: value.location.y, half: half)
                            dragSpeed = next
                            onDrag(fan.rpm(forFraction: next))
                            tick(next)
                        }
                        .onEnded { value in
                            onCommit(fan.rpm(forFraction: speed(at: value.location.y, half: half)))
                        }
                )
                // Also runs when a drag is interrupted, which never reaches `onEnded`.
                .onChange(of: isDragging) { _, dragging in
                    guard !dragging else { return }
                    dragSpeed = nil
                    lastDetent = -1
                    onEnd()
                }
                .onHover(perform: updateCursor)
                .help("Drag to set a speed. For small steps, hold Option and scroll.")
                .contextMenu {
                    ForEach([0.0, 0.5, 1.0], id: \.self) { share in
                        let rpm = fan.rpm(forFraction: share)
                        Button("Hold at \(rpmText(rpm)) rpm") { onCommit(rpm) }
                    }
                }
            }
        }
        .overlay(alignment: .leading) {
            if focused {
                Rectangle().strokeBorder(Color.accentColor, lineWidth: 3).frame(width: grab)
            }
        }
        .focusable(interactions: .activate)
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(keys: [.leftArrow, .downArrow]) { _ in nudge(-0.05); return .handled }
        .onKeyPress(keys: [.rightArrow, .upArrow]) { _ in nudge(0.05); return .handled }
        .onDisappear { updateCursor(false) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(fan.label) speed")
        .accessibilityValue("\(rpmText(fan.currentRPM)) rpm")
        .accessibilityAdjustableAction { nudge($0 == .increment ? 0.05 : -0.05) }
    }

    private var tabWidth: CGFloat { compact ? 30 : 46 }
    private var tabHeight: CGFloat { compact ? 11 : 17 }

    private var tab: some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(Skin.shutter)
            .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.white.opacity(0.18), lineWidth: 1))
            .overlay {
                HStack(spacing: 3) {
                    ForEach(0..<4, id: \.self) { _ in
                        Color.white.opacity(0.6).frame(width: 1, height: tabHeight * 0.5)
                    }
                }
                .offset(x: thickness / 2)
            }
            .frame(width: tabWidth, height: tabHeight)
    }

    private func speed(at y: CGFloat, half: CGFloat) -> Double {
        Airflow.speed(forGap: Double(abs(y - half) / half))
    }

    private func nudge(_ step: Double) {
        let next = max(0, min(1, speed + step))
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        onCommit(fan.rpm(forFraction: next))
    }

    /// One haptic tick per tenth of travel.
    private func tick(_ speed: Double) {
        let detent = Int((speed * 10).rounded())
        guard detent != lastDetent else { return }
        if lastDetent >= 0 {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        lastDetent = detent
    }

    private func updateCursor(_ inside: Bool) {
        if inside && !cursorPushed {
            NSCursor.resizeUpDown.push()
        } else if !inside && cursorPushed {
            NSCursor.pop()
        }
        cursorPushed = inside
    }
}
