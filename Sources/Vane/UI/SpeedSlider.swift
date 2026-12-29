// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import AppKit
import VaneCore

/// Sets a fan's speed. The knob is the speed that was asked for; the dark line is the speed the fan has reached.
struct SpeedSlider: View {
    let fan: FanState
    /// False while macOS decides the speed, when there is nothing asked for to show.
    let isControlled: Bool
    let onDrag: (Double) -> Void
    let onCommit: (Double) -> Void
    let onEnd: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @State private var dragSpeed: Double?
    @GestureState private var isDragging = false
    @State private var lastDetent = -1
    @State private var scrollTotal: CGFloat = 0
    @State private var hovering = false

    private let knob: CGFloat = 16

    private var asked: Double { isControlled ? fan.targetFraction : fan.currentFraction }

    var body: some View {
        GeometryReader { geo in
            let travel = max(1, geo.size.width - knob)
            let reached = fan.currentRPM < Airflow.stoppedBelow ? 0 : fan.currentFraction

            ZStack(alignment: .leading) {
                Capsule().fill(Skin.track).frame(height: 5)
                Capsule().fill(Skin.ink).frame(width: knob / 2 + travel * reached, height: 5)
                Circle()
                    .fill(Skin.ink)
                    .overlay(Circle().strokeBorder(Skin.surface, lineWidth: 2))
                    .frame(width: knob + (hovering || dragSpeed != nil ? 3 : 0), height: knob + (hovering || dragSpeed != nil ? 3 : 0))
                    .frame(width: knob, height: knob)
                    .offset(x: travel * (dragSpeed ?? asked))
            }
            .frame(maxHeight: .infinity)
            .animation(dragSpeed != nil || reduceMotion ? nil : Motion.settle, value: asked)
            .animation(reduceMotion ? nil : Motion.settle, value: reached)
            .contentShape(Rectangle())
            .background {
                ScrollWheelObserver { delta in
                    scrollTotal += delta
                    guard abs(scrollTotal) >= 4 else { return }
                    let step = scrollTotal > 0 ? 0.025 : -0.025
                    scrollTotal = 0
                    nudge(step)
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isDragging) { _, state, _ in state = true }
                    .onChanged { value in
                        let next = speed(at: value.location.x, travel: travel)
                        dragSpeed = next
                        onDrag(fan.rpm(forFraction: next))
                        tick(next)
                    }
                    .onEnded { value in
                        onCommit(fan.rpm(forFraction: speed(at: value.location.x, travel: travel)))
                    }
            )
            // Also runs when a drag is interrupted, which never reaches `onEnded`.
            .onChange(of: isDragging) { _, dragging in
                guard !dragging else { return }
                dragSpeed = nil
                lastDetent = -1
                onEnd()
            }
        }
        .frame(height: 28)
        .onHover { hovering = $0 }
        .help("Drag to set a speed. For small steps, hold Option and scroll.")
        .contextMenu {
            ForEach([0.0, 0.5, 1.0], id: \.self) { share in
                let rpm = fan.rpm(forFraction: share)
                Button("Hold at \(rpmText(rpm)) rpm") { onCommit(rpm) }
            }
        }
        .overlay {
            if focused {
                RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor, lineWidth: 2.5).padding(.horizontal, -4)
            }
        }
        .focusable(interactions: .activate)
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(keys: [.leftArrow, .downArrow]) { _ in nudge(-0.05); return .handled }
        .onKeyPress(keys: [.rightArrow, .upArrow]) { _ in nudge(0.05); return .handled }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(fan.label) speed")
        .accessibilityValue("\(rpmText(fan.currentRPM)) rpm")
        .accessibilityAdjustableAction { nudge($0 == .increment ? 0.05 : -0.05) }
    }

    private func speed(at x: CGFloat, travel: CGFloat) -> Double {
        Double(max(0, min(1, (x - knob / 2) / travel)))
    }

    private func nudge(_ step: Double) {
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        onCommit(fan.rpm(forFraction: max(0, min(1, asked + step))))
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
}
