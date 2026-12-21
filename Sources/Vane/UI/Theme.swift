// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import AppKit
import VaneCore

/// Surface and ink colours. The body is metal: aluminium in light appearance, graphite in dark.
/// Nothing here carries meaning by hue. Hue is reserved for temperature (see `Heat`).
enum Skin {
    static let body = dynamic(light: 0xD9DCDD, dark: 0x2B2F31)
    static let keyTop = dynamic(light: 0xE9EBEB, dark: 0x3A3F42)
    static let keyBottom = dynamic(light: 0xD6D9DA, dark: 0x2E3335)
    static let sunk = dynamic(light: 0xC3C8CA, dark: 0x1D2021)
    static let ink = dynamic(light: 0x17191A, dark: 0xF0F2F2)
    static let inkSecondary = dynamic(light: 0x4D5356, dark: 0xAAB1B4)
    static let track = dynamic(light: 0xBCC1C3, dark: 0x43494C)
    static let seamShade = dynamic(light: 0x000000, dark: 0x000000, lightAlpha: 0.20, darkAlpha: 0.50)
    static let seamLight = dynamic(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.65, darkAlpha: 0.07)

    private static func dynamic(light: Int, dark: Int, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? dark : light
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: isDark ? darkAlpha : lightAlpha
            )
        })
    }
}

/// The only source of hue in the app: a continuous temperature colour, cool sea-glass through pale daylight to ember.
enum Heat {
    private typealias RGB = (Double, Double, Double)

    /// Light seen inside the dark duct, and marks on the graphite body.
    private static let glow: [(celsius: Double, rgb: RGB)] = [
        (30, (0.16, 0.48, 0.56)),
        (48, (0.36, 0.69, 0.69)),
        (57, (0.80, 0.84, 0.74)),
        (66, (0.95, 0.76, 0.40)),
        (76, (0.95, 0.52, 0.22)),
        (92, (0.88, 0.22, 0.14))
    ]

    /// Deeper version for marks on the aluminium body, where pale tones would vanish.
    private static let pigment: [(celsius: Double, rgb: RGB)] = [
        (30, (0.10, 0.38, 0.46)),
        (48, (0.10, 0.48, 0.48)),
        (57, (0.46, 0.52, 0.26)),
        (66, (0.74, 0.50, 0.06)),
        (76, (0.82, 0.36, 0.08)),
        (92, (0.78, 0.15, 0.10))
    ]

    /// `lift` mixes toward white, for the brightest part of a lit surface.
    static func light(_ celsius: Double, lift: Double = 0) -> Color {
        let rgb = sample(glow, at: celsius)
        return Color(
            red: rgb.0 + (1 - rgb.0) * lift,
            green: rgb.1 + (1 - rgb.1) * lift,
            blue: rgb.2 + (1 - rgb.2) * lift
        )
    }

    /// For lines, bars and lamps drawn on the body.
    static func mark(_ celsius: Double) -> Color {
        let onLight = sample(pigment, at: celsius)
        let onDark = sample(glow, at: celsius)
        return Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? onDark : onLight
            return NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        })
    }

    /// Mark colours covering a temperature range, for plots with temperature on an axis.
    static func gradient(from low: Double, to high: Double) -> Gradient {
        Gradient(colors: (0...12).map { mark(low + (high - low) * Double($0) / 12) })
    }

    private static func sample(_ stops: [(celsius: Double, rgb: RGB)], at celsius: Double) -> RGB {
        guard celsius > stops[0].celsius else { return stops[0].rgb }
        for (low, high) in zip(stops, stops.dropFirst()) where celsius <= high.celsius {
            let t = (celsius - low.celsius) / (high.celsius - low.celsius)
            return (
                low.rgb.0 + (high.rgb.0 - low.rgb.0) * t,
                low.rgb.1 + (high.rgb.1 - low.rgb.1) * t,
                low.rgb.2 + (high.rgb.2 - low.rgb.2) * t
            )
        }
        return stops[stops.count - 1].rgb
    }
}

enum Motion {
    /// Vanes and keys: quick start, no overshoot.
    static let mechanical = Animation.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.42)
    static let numeric = Animation.easeOut(duration: 0.28)
}

extension Font {
    /// Wide numerals for live readings.
    static func reading(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight).width(.expanded).monospacedDigit()
    }
}

/// A panel gap: one dark line with light catching its lower or right edge.
struct Seam: View {
    var axis: Axis = .horizontal

    var body: some View {
        let layout = axis == .horizontal
            ? AnyLayout(VStackLayout(spacing: 0))
            : AnyLayout(HStackLayout(spacing: 0))
        layout {
            Skin.seamShade.frame(width: axis == .vertical ? 1 : nil, height: axis == .horizontal ? 1 : nil)
            Skin.seamLight.frame(width: axis == .vertical ? 1 : nil, height: axis == .horizontal ? 1 : nil)
        }
        .accessibilityHidden(true)
    }
}

/// Plain text action. Used where a key would overstate the importance.
struct QuietButtonStyle: ButtonStyle {
    var prominent = false
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: prominent ? .semibold : .regular))
            .foregroundStyle(prominent || hovering ? Skin.ink : Skin.inkSecondary)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

func rpmText(_ value: Double) -> String {
    Int(value.rounded()).formatted(.number)
}

/// Lightweight native scroll-wheel listener for fine RPM nudging.
struct ScrollWheelObserver: NSViewRepresentable {
    let onScroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> ScrollCatcherView {
        let view = ScrollCatcherView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ nsView: ScrollCatcherView, context: Context) {
        nsView.onScroll = onScroll
    }

    final class ScrollCatcherView: NSView {
        var onScroll: ((CGFloat) -> Void)?
        nonisolated(unsafe) private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if monitor == nil && window != nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                    guard let self, let window = self.window, event.window === window else { return event }
                    let local = self.convert(event.locationInWindow, from: nil)
                    if self.bounds.contains(local) {
                        let delta = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
                            ? event.scrollingDeltaY
                            : event.scrollingDeltaX
                        if abs(delta) > 0.2 {
                            self.onScroll?(delta)
                        }
                        return nil
                    }
                    return event
                }
            } else if window == nil, let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }
    }
}
