// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import AppKit
import VaneCore

/// The speed control: a bank of vertical vanes that open from the left as speed rises.
///
/// - Vane angle shows the speed that was asked for.
/// - Light behind the vanes shows the speed the fan has actually reached.
/// - The colour of that light is the current temperature.
///
/// Drag, scroll, or use the arrow keys to set a speed.
struct VentView: View {
    let fan: FanState
    /// False while macOS decides the speed; the vanes then follow the measured speed.
    let isControlled: Bool
    let celsius: Double
    var vanePitch: CGFloat = 14
    /// Speed under the pointer during a drag, shared so the readout can follow it.
    @Binding var draftRPM: Double?
    let onCommit: (Double) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var focused: Bool
    @State private var dragFraction: Double?
    @State private var lastDetent = -1
    @State private var scrollTotal: CGFloat = 0
    @State private var cursorPushed = false

    private let inset: CGFloat = 24

    private var isRunning: Bool { fan.currentRPM >= 200 }
    private var fraction: Double {
        dragFraction ?? (isControlled ? fan.targetFraction : fan.currentFraction)
    }

    var body: some View {
        GeometryReader { geo in
            let travel = max(1, geo.size.width - inset * 2)

            ZStack(alignment: .topLeading) {
                VaneBank(
                    target: fraction,
                    actual: fan.currentFraction,
                    running: isRunning || isControlled || dragFraction != nil ? 1 : 0,
                    celsius: celsius,
                    pitch: vanePitch,
                    inset: inset,
                    isDark: colorScheme == .dark
                )
                .animation(dragFraction != nil || reduceMotion ? nil : Motion.mechanical, value: fraction)
                .animation(reduceMotion ? nil : Motion.mechanical, value: fan.currentRPM)
                .animation(reduceMotion ? nil : Motion.mechanical, value: isControlled)

                VentTab(isDark: colorScheme == .dark, isHeld: dragFraction != nil)
                    .frame(width: 14, height: min(52, geo.size.height * 0.42))
                    .position(x: inset + travel * fraction, y: geo.size.height / 2)
                    .animation(dragFraction != nil || reduceMotion ? nil : Motion.mechanical, value: fraction)

                ScrollWheelObserver { delta in
                    scrollTotal += delta
                    guard abs(scrollTotal) >= 4 else { return }
                    let step = scrollTotal > 0 ? 0.025 : -0.025
                    scrollTotal = 0
                    nudge(step)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let next = max(0, min(1, Double((value.location.x - inset) / travel)))
                        dragFraction = next
                        draftRPM = fan.rpm(forFraction: next)
                        tick(next)
                    }
                    .onEnded { value in
                        let next = max(0, min(1, Double((value.location.x - inset) / travel)))
                        onCommit(fan.rpm(forFraction: next))
                        dragFraction = nil
                        draftRPM = nil
                        lastDetent = -1
                    }
            )
        }
        .overlay {
            if focused {
                Rectangle().strokeBorder(Color.accentColor, lineWidth: 3)
            }
        }
        .focusable(interactions: .activate)
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(keys: [.leftArrow, .downArrow]) { _ in nudge(-0.05); return .handled }
        .onKeyPress(keys: [.rightArrow, .upArrow]) { _ in nudge(0.05); return .handled }
        .onHover(perform: updateCursor)
        .onDisappear { updateCursor(false) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(fan.label) speed")
        .accessibilityValue("\(rpmText(fan.currentRPM)) rpm")
        .accessibilityAdjustableAction { nudge($0 == .increment ? 0.05 : -0.05) }
    }

    private func nudge(_ step: Double) {
        let next = max(0, min(1, fraction + step))
        guard next != fraction || !isControlled else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        onCommit(fan.rpm(forFraction: next))
    }

    /// One haptic tick per tenth of travel, like a tab passing over vanes.
    private func tick(_ fraction: Double) {
        let detent = Int((fraction * 10).rounded())
        guard detent != lastDetent else { return }
        if lastDetent >= 0 {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        lastDetent = detent
    }

    private func updateCursor(_ inside: Bool) {
        if inside && !cursorPushed {
            NSCursor.resizeLeftRight.push()
        } else if !inside && cursorPushed {
            NSCursor.pop()
        }
        cursorPushed = inside
    }
}

/// The grip that rides on the vanes at the chosen speed.
private struct VentTab: View {
    let isDark: Bool
    let isHeld: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        shape
            .fill(
                LinearGradient(
                    colors: isDark
                        ? [Color(white: 0.96), Color(white: 0.74)]
                        : [Color(white: 0.27), Color(white: 0.12)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .overlay {
                VStack(spacing: 3) {
                    ForEach(0..<4, id: \.self) { _ in
                        Rectangle()
                            .fill(isDark ? Color.black.opacity(0.35) : Color.white.opacity(0.30))
                            .frame(width: 6, height: 1)
                    }
                }
            }
            .overlay(shape.strokeBorder(Color.white.opacity(isDark ? 0.8 : 0.22), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.55), radius: isHeld ? 2 : 5, y: isHeld ? 1 : 3)
            .allowsHitTesting(false)
    }
}

/// Draws the vanes. Redraws only when a value changes or animates; there is no idle loop.
private struct VaneBank: View, Animatable {
    var target: Double
    var actual: Double
    var running: Double
    var celsius: Double
    let pitch: CGFloat
    let inset: CGFloat
    let isDark: Bool

    nonisolated var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>> {
        get { .init(.init(target, actual), .init(running, celsius)) }
        set {
            target = newValue.first.first
            actual = newValue.first.second
            running = newValue.second.first
            celsius = newValue.second.second
        }
    }

    var body: some View {
        Canvas { context, size in
            draw(in: &context, size: size)
        }
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        // Whole-point cells keep every edge crisp; the last vane may run under the right side of the body.
        let cell = pitch
        let count = Int((size.width / cell).rounded(.up))
        let travel = size.width - inset * 2
        let rail: CGFloat = 7
        let tone = isDark ? 0.40 : 0.84

        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.045, green: 0.055, blue: 0.06)))

        for index in 0..<count {
            let x = CGFloat(index) * cell
            let position = Double((x + cell / 2 - inset) / travel)
            let open = openness(at: position)

            // Lit interior behind this vane.
            let light = 0.34 + 0.66 * running * smooth((actual - position) / 0.10 + 0.5) * min(1, actual * 12)
            context.fill(
                Path(CGRect(x: x, y: rail, width: cell, height: size.height - rail * 2)),
                with: .linearGradient(
                    // A soft glow low in the duct, fading toward both rails.
                    Gradient(stops: (0...10).map { step in
                        let y = Double(step) / 10
                        let glow = exp(-pow((y - 0.64) / 0.36, 2))
                        return .init(
                            color: Heat.light(celsius, lift: 0.34 * glow * light).opacity((0.12 + 0.88 * glow) * light),
                            location: y
                        )
                    }),
                    startPoint: CGPoint(x: 0, y: rail),
                    endPoint: CGPoint(x: 0, y: size.height - rail)
                )
            )

            // The vane turns about its centre: narrower as it opens, near edge slightly taller.
            let width = (cell - 1.4) * (1 - 0.66 * open)
            let left = x + (cell - width) / 2
            let right = left + width
            let depth = 4 * open
            var face = Path()
            face.move(to: CGPoint(x: left, y: rail + depth))
            face.addLine(to: CGPoint(x: right, y: rail - depth * 0.5))
            face.addLine(to: CGPoint(x: right, y: size.height - rail + depth * 0.5))
            face.addLine(to: CGPoint(x: left, y: size.height - rail - depth))
            face.closeSubpath()

            // Shadow the turned vane throws across the duct behind it.
            context.fill(
                Path(CGRect(x: right, y: rail, width: max(0, x + cell - right), height: size.height - rail * 2)),
                with: .linearGradient(
                    Gradient(colors: [.black.opacity(0.62 * open), .clear]),
                    startPoint: CGPoint(x: right, y: 0),
                    endPoint: CGPoint(x: x + cell, y: 0)
                )
            )

            let shade = tone * (1 - 0.42 * open)
            context.fill(
                face,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(white: min(1, shade * 1.10)),
                        Color(white: shade * 0.95),
                        Color(white: shade * 0.70)
                    ]),
                    startPoint: CGPoint(x: left, y: 0),
                    endPoint: CGPoint(x: right, y: 0)
                )
            )
            // Interior light spilling onto a turned vane.
            context.fill(face, with: .color(Heat.light(celsius).opacity(0.30 * open * light)))

            // Lit leading edge.
            var edge = Path()
            edge.move(to: CGPoint(x: left + 0.5, y: rail + depth))
            edge.addLine(to: CGPoint(x: left + 0.5, y: size.height - rail - depth))
            context.stroke(edge, with: .color(.white.opacity((isDark ? 0.24 : 0.60) + 0.30 * open)), lineWidth: 1)
        }

        // Overhead light: brighter at the top of the vanes, falling off below, with the body's cast shadow.
        let full = Path(CGRect(origin: .zero, size: size))
        context.fill(
            full,
            with: .linearGradient(
                Gradient(stops: [
                    .init(color: .white.opacity(isDark ? 0.10 : 0.16), location: 0),
                    .init(color: .clear, location: 0.45),
                    .init(color: .black.opacity(isDark ? 0.34 : 0.20), location: 1)
                ]),
                startPoint: .zero,
                endPoint: CGPoint(x: 0, y: size.height)
            )
        )
        context.fill(
            Path(CGRect(x: 0, y: 0, width: size.width, height: 16)),
            with: .linearGradient(
                Gradient(colors: [.black.opacity(0.62), .clear]),
                startPoint: .zero,
                endPoint: CGPoint(x: 0, y: 16)
            )
        )
        context.fill(
            Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)),
            with: .color(.white.opacity(isDark ? 0.10 : 0.70))
        )
    }

    /// Closed when the fan is off, cracked open while it runs, fully turned up to the chosen speed.
    private func openness(at position: Double) -> Double {
        let resting = 0.20 * running
        let wave = smooth((target - position) / 0.12 + 0.5 + 0.5 * target) * min(1, target * 10)
        return resting + (1 - resting) * wave
    }

    private func smooth(_ value: Double) -> Double {
        let t = max(0, min(1, value))
        return t * t * (3 - 2 * t)
    }
}
