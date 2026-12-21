// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI

/// An opening cut into the metal body. Everything lit in the app sits inside one of these.
/// Dark in both appearances, so light inside it always reads as light.
struct Recess: View {
    @Environment(\.colorScheme) private var colorScheme

    static let ink = Color(white: 0.96)
    static let inkSecondary = Color(white: 0.70)

    var body: some View {
        Color(red: 0.045, green: 0.055, blue: 0.06)
            .overlay(alignment: .top) {
                LinearGradient(colors: [.black.opacity(0.75), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 12)
            }
            .overlay(alignment: .bottom) {
                Color.white.opacity(colorScheme == .dark ? 0.12 : 0.75).frame(height: 1)
            }
            .accessibilityHidden(true)
    }
}

/// Shared drawing for lit slots, so temperatures, history and curve are visibly one mechanism.
extension GraphicsContext {
    /// Light rising from `floor` to `level`, brightest at the top, with a little spill above.
    func drawLight(x: CGFloat, width: CGFloat, level: CGFloat, floor: CGFloat, celsius: Double, strength: Double = 1) {
        guard floor > level else { return }
        let spill = min(18, level)
        fill(
            Path(CGRect(x: x, y: level - spill, width: width, height: spill)),
            with: .linearGradient(
                Gradient(colors: [.clear, Heat.light(celsius).opacity(0.38 * strength)]),
                startPoint: CGPoint(x: 0, y: level - spill),
                endPoint: CGPoint(x: 0, y: level)
            )
        )
        fill(
            Path(CGRect(x: x, y: level, width: width, height: floor - level)),
            with: .linearGradient(
                Gradient(stops: [
                    .init(color: Heat.light(celsius, lift: 0.30).opacity(strength), location: 0),
                    .init(color: Heat.light(celsius).opacity(0.80 * strength), location: 0.30),
                    .init(color: Heat.light(celsius).opacity(0.22 * strength), location: 1)
                ]),
                startPoint: CGPoint(x: 0, y: level),
                endPoint: CGPoint(x: 0, y: floor)
            )
        )
        fill(
            Path(CGRect(x: x, y: level, width: width, height: 1.5)),
            with: .color(Heat.light(celsius, lift: 0.75).opacity(strength))
        )
    }

    /// A thin upright divider between slots, catching light from above.
    func drawFin(x: CGFloat, width: CGFloat, top: CGFloat, floor: CGFloat) {
        fill(
            Path(CGRect(x: x, y: top, width: width, height: floor - top)),
            with: .linearGradient(
                Gradient(colors: [Color(white: 0.46), Color(white: 0.20)]),
                startPoint: CGPoint(x: 0, y: top),
                endPoint: CGPoint(x: 0, y: floor)
            )
        )
    }

    /// A slot whose vane is still shut.
    func drawShutVane(x: CGFloat, width: CGFloat, top: CGFloat, floor: CGFloat) {
        fill(
            Path(CGRect(x: x, y: top, width: width, height: floor - top)),
            with: .linearGradient(
                Gradient(colors: [Color(white: 0.30), Color(white: 0.17)]),
                startPoint: CGPoint(x: x, y: top),
                endPoint: CGPoint(x: x + width, y: floor)
            )
        )
        fill(
            Path(CGRect(x: x, y: top, width: 0.5, height: floor - top)),
            with: .color(.white.opacity(0.22))
        )
    }
}
