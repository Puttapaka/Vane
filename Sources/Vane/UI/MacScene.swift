// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import VaneCore

/// The Mac, taken apart, with its moving fan and air.
struct MacScene: View {
    let controller: FanController
    /// The part of the picture to show, in the picture's own points.
    /// By default all of it, with room below for the shadow.
    var crop = CGRect(x: 0, y: 0, width: MacModel.size.width, height: MacModel.size.height + 50)
    let scale: CGFloat
    /// 0 with the Mac closed, 1 with its layers lifted apart.
    var lift: Double = 1
    /// Off for a close-up of the fan and the logic board.
    var showsCase = true

    @AppStorage("vane.movingAir") private var movingAir = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activeState

    private var model: MacModel {
        let whole = MacModel(controller)
        return showsCase ? whole : MacModel(fans: whole.fans, hasBattery: false)
    }

    var body: some View {
        let hottest = controller.chipTemperature ?? 0
        ZStack(alignment: .topLeading) {
            if showsCase {
                MacLayerView(model: model, layer: .base, crop: crop, scale: scale).equatable()
            }
            ZStack(alignment: .topLeading) {
                MacLayerView(model: model, layer: .board, crop: crop, scale: scale).equatable()
                // Rounded, so the chip is only drawn again when its colour can change.
                ChipFace(
                    model: model,
                    cpu: (controller.celsius("cpu") ?? hottest).rounded(),
                    gpu: (controller.celsius("gpu") ?? hottest).rounded(),
                    crop: crop,
                    scale: scale
                )
                .equatable()
            }
            .offset(y: MacModel.Layer.board.drop * scale * (1 - lift))
            ZStack(alignment: .topLeading) {
                MacLayerView(model: model, layer: .cooling, crop: crop, scale: scale).equatable()
                FanAirView(
                    model: model,
                    // Rounded to what the eye can see, so small wobbles in the reading change nothing.
                    drives: controller.fans.prefix(model.fans).map {
                        (Airflow.drive(rpm: $0.currentRPM, maxRPM: $0.maxRPM) * 50).rounded() / 50
                    },
                    celsius: hottest,
                    isMoving: movingAir && !reduceMotion && activeState != .inactive,
                    crop: crop,
                    scale: scale
                )
            }
            .offset(y: MacModel.Layer.cooling.drop * scale * (1 - lift))
        }
        .frame(width: crop.width * scale, height: crop.height * scale, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

extension MacModel {
    @MainActor
    init(_ controller: FanController) {
        self.init(fans: controller.fans.count > 1 ? 2 : 1, hasBattery: controller.celsius("battery") != nil)
    }
}

extension FanController {
    func celsius(_ sensor: String) -> Double? { sensors.first { $0.id == sensor }?.celsius }

    /// The hottest part of the chip, leaving out the battery.
    var chipTemperature: Double? { sensors.filter { $0.id != "battery" }.map(\.celsius).max() }

    var isCoolingDown: Bool { cooldownSecondsRemaining > 0 }
}

/// The Mac with a label for each part. Every control sits beside the part it belongs to.
struct MacStage: View {
    let controller: FanController
    @Binding var draftRPM: Double?
    let lift: Double
    let onShowApps: () -> Void

    /// Where the labels start, in the picture's own points.
    private static let column: CGFloat = 592

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / MacModel.size.width, geo.size.height / MacModel.size.height)
            let left = (geo.size.width - MacModel.size.width * scale) / 2
            let top = (geo.size.height - MacModel.size.height * scale) / 2
            let model = MacModel(controller)
            let labels = tops(model)

            ZStack(alignment: .topLeading) {
                MacScene(controller: controller, scale: scale, lift: lift)

                LeaderLines(
                    lines: zip([model.fanAnchor, model.chipAnchor, model.batteryAnchor], labels).map {
                        .init(from: $0 * scale, to: CGPoint(x: (Self.column - 10) * scale, y: $1 * scale + 9))
                    }
                )
                .opacity(max(0, lift * 3 - 2))

                Group {
                    FanLabel(controller: controller, draftRPM: $draftRPM)
                        .offset(y: labels[0] * scale)
                    ChipLabel(controller: controller, onShowApps: onShowApps)
                        .offset(y: labels[1] * scale)
                    if model.hasBattery {
                        BatteryLabel(controller: controller)
                            .offset(y: labels[2] * scale)
                    }
                }
                .frame(width: max(158, 196 * min(scale, 1.2)), alignment: .leading)
                .offset(x: Self.column * scale)
            }
            .offset(x: left, y: top)
        }
    }

    private func tops(_ model: MacModel) -> [CGFloat] {
        // Below the stream of air, which would make the first label hard to read.
        let chip: CGFloat = model.fans > 1 ? 412 : 380
        return model.hasBattery ? [262, chip, chip + 128] : [262, chip]
    }
}

private func * (point: CGPoint, scale: CGFloat) -> CGPoint { CGPoint(x: point.x * scale, y: point.y * scale) }

/// A thin line from each part to its label.
private struct LeaderLines: View {
    struct Line: Equatable { let from: CGPoint, to: CGPoint }
    let lines: [Line]

    var body: some View {
        Canvas { context, _ in
            for line in lines {
                let rise = abs(line.to.y - line.from.y)
                var path = Path()
                path.move(to: line.from)
                path.addLine(to: CGPoint(x: min(line.to.x - 12, line.from.x + max(22, rise * 0.75)), y: line.to.y))
                path.addLine(to: line.to)
                context.stroke(path, with: .color(Skin.ink), lineWidth: 1.2)
                let dot = Path(ellipseIn: CGRect(x: line.from.x - 3.6, y: line.from.y - 3.6, width: 7.2, height: 7.2))
                context.fill(dot, with: .color(Skin.surface))
                context.stroke(dot, with: .color(Skin.ink), lineWidth: 1.4)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The name of a part, its main reading, and whatever belongs to it.
private struct PartLabel<Detail: View>: View {
    let name: String
    /// Left out when each fan shows its own.
    let value: String?
    var unit: String?
    @ViewBuilder let detail: Detail

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name)
                .font(.vane(14))
                .frame(height: 18)
            if let value {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(value)
                        .font(.vane(34, .bold))
                        .tracking(-0.8)
                        .monospacedDigit()
                    if let unit { Text(unit).font(.vane(15)) }
                }
                .frame(height: 38)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(name), \(value) \(unit ?? "")")
            }
            detail
        }
        .foregroundStyle(Skin.ink)
        .lineLimit(1)
    }
}

private struct FanLabel: View {
    let controller: FanController
    @Binding var draftRPM: Double?

    var body: some View {
        let isOff = draftRPM == nil && controller.primaryRPM < Airflow.stoppedBelow
        let several = controller.fans.count > 1
        PartLabel(
            name: several ? "Fans" : "Fan",
            value: several ? nil : isOff ? "Off" : rpmText(draftRPM ?? controller.primaryRPM),
            unit: isOff ? nil : "rpm"
        ) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(controller.fans.enumerated()), id: \.element.id) { index, fan in
                    if several {
                        HStack(alignment: .firstTextBaseline) {
                            Text(fan.label)
                            Spacer()
                            Text(fan.currentRPM < Airflow.stoppedBelow ? "Off" : "\(rpmText(fan.currentRPM)) rpm")
                                .font(.vane(15, .bold))
                                .monospacedDigit()
                        }
                        .font(.vane(13))
                        .frame(height: 20)
                        .accessibilityHidden(true)
                    }
                    SpeedSlider(
                        fan: fan,
                        isControlled: controller.mode != .auto || controller.isCoolingDown,
                        onDrag: { draftRPM = $0 },
                        onCommit: { controller.setTargetRPM($0, forFan: index) },
                        onEnd: { draftRPM = nil }
                    )
                }
            }
        }
    }
}

private struct ChipLabel: View {
    let controller: FanController
    let onShowApps: () -> Void

    var body: some View {
        let parts = controller.sensors.filter { $0.id != "battery" }
        PartLabel(
            name: ChipInfo.current.name.map { "\($0) chip" } ?? "Chip",
            value: controller.chipTemperature.map { controller.temperatureUnit.format($0, decimals: 0) } ?? "–"
        ) {
            VStack(alignment: .leading, spacing: 3) {
                if parts.isEmpty {
                    Text("No temperature reading")
                } else {
                    HStack(spacing: 10) {
                        ForEach(parts) { part in
                            Text("\(part.label) \(controller.temperatureUnit.format(part.celsius, decimals: 0))")
                                .accessibilityLabel(part.label)
                                .accessibilityValue(controller.temperatureUnit.format(part.celsius))
                        }
                    }
                    .monospacedDigit()
                }
                if let app = controller.busyApps.first, app.percent >= 50 {
                    Button("\(app.name) is working hardest", action: onShowApps)
                        .buttonStyle(QuietButtonStyle(size: 12.5, inset: 1))
                        .truncationMode(.middle)
                        .help("Show the busiest apps")
                }
            }
            .font(.vane(12.5))
            .foregroundStyle(Skin.inkSecondary)
            .minimumScaleFactor(0.85)
            .padding(.top, 3)
        }
    }
}

private struct BatteryLabel: View {
    @Bindable var controller: FanController

    var body: some View {
        PartLabel(
            name: "Battery",
            value: controller.celsius("battery").map { controller.temperatureUnit.format($0, decimals: 0) } ?? "–"
        ) {
            Toggle(isOn: $controller.autoOnBattery) {
                Text("Auto on battery").font(.vane(12.5))
            }
            .toggleStyle(SmallSwitchStyle())
            .padding(.top, 4)
            .help("Let macOS run the fan whenever this Mac is on battery power")
        }
    }
}

/// A switch in front of its label.
struct SmallSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                SwitchTrack(isOn: configuration.isOn, height: 20)
                configuration.label
            }
            .frame(minHeight: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}

struct SwitchTrack: View {
    let isOn: Bool
    let height: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Capsule()
            .fill(isOn ? Skin.ink : Skin.track)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle().fill(isOn ? Skin.surface : .white).padding(height * 0.12)
            }
            .frame(width: height * 1.7, height: height)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isOn)
    }
}
