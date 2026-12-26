// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import AppKit
import VaneCore

/// Surfaces and ink. Nothing here carries meaning by hue; hue is reserved for temperature (see `Heat`).
enum Skin {
    static let bodyTop = dynamic(light: 0xF4F7F7, dark: 0x1D282D)
    static let bodyBottom = dynamic(light: 0xDCE5E8, dark: 0x162024)
    /// Inside the tunnel.
    static let tunnel = dynamic(light: 0xFCFDFD, dark: 0x0D1417)
    /// The band the modes stand on, and labels over the tunnel.
    static let frame = dynamic(light: 0x24343B, dark: 0x080D0F)
    /// The intake shutters: always clearly apart from the tunnel behind them.
    static let shutter = dynamic(light: 0x24343B, dark: 0x51656E)
    /// The logic board and what is on it. All neutral, and quieter than the air passing over.
    static let board = dynamic(light: 0xEFF4F5, dark: 0x131F24)
    static let trace = dynamic(light: 0xC9D6DA, dark: 0x2B414B)
    static let traceStrong = dynamic(light: 0xB6C6CB, dark: 0x3A535E)
    static let component = dynamic(light: 0xB4C2C7, dark: 0x31464F)
    static let contact = dynamic(light: 0xDDE6E8, dark: 0x4A5F68)
    static let sink = dynamic(light: 0xE3EAEC, dark: 0x17242A)
    static let fin = dynamic(light: 0x8FA1A8, dark: 0x6B8089)
    static let package = dynamic(light: 0x31434B, dark: 0x2B3D45)
    static let ink = dynamic(light: 0x16242B, dark: 0xEEF4F5)
    static let inkSecondary = dynamic(light: 0x4C5E66, dark: 0x9FB1B8)
    static let line = dynamic(light: 0xB9C6CB, dark: 0x34454C)
    static let onFrame = Color(red: 0.97, green: 0.98, blue: 0.98)
    static let onFrameSecondary = Color(red: 0.70, green: 0.77, blue: 0.80)

    static var body: LinearGradient {
        LinearGradient(colors: [bodyTop, bodyBottom], startPoint: .top, endPoint: .bottom)
    }

    static func dynamic(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        })
    }
}

/// The only source of hue in the app: sea blue when cool, through sage and amber to red when hot.
enum Heat {
    typealias RGB = (Double, Double, Double)

    private static let stops: [(celsius: Double, rgb: RGB)] = [
        (30, (0.16, 0.48, 0.56)),
        (46, (0.33, 0.65, 0.67)),
        (56, (0.74, 0.74, 0.54)),
        (64, (0.92, 0.63, 0.27)),
        (74, (0.91, 0.41, 0.18)),
        (92, (0.80, 0.19, 0.13))
    ]

    static func color(_ celsius: Double) -> Color {
        color(sample(celsius))
    }

    /// Air that has not warmed up is a quiet slate; it takes on the temperature colour as it heats.
    static func airRGB(_ celsius: Double, isDark: Bool) -> RGB {
        let slate: RGB = isDark ? (0.46, 0.57, 0.62) : (0.60, 0.69, 0.73)
        guard celsius < 46 else { return sample(celsius) }
        return blend(slate, sample(46), max(0, (celsius - 31) / 15))
    }

    /// Text on a surface of this temperature.
    static func ink(on celsius: Double) -> Color {
        celsius < 42 || celsius > 84 ? .white : Color(red: 0.09, green: 0.14, blue: 0.17)
    }

    static func gradient(from low: Double, to high: Double) -> Gradient {
        Gradient(colors: (0...12).map { color(low + (high - low) * Double($0) / 12) })
    }

    private static func color(_ rgb: RGB) -> Color { Color(red: rgb.0, green: rgb.1, blue: rgb.2) }

    private static func blend(_ a: RGB, _ b: RGB, _ t: Double) -> RGB {
        (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t)
    }

    private static func sample(_ celsius: Double) -> RGB {
        guard celsius > stops[0].celsius else { return stops[0].rgb }
        for (low, high) in zip(stops, stops.dropFirst()) where celsius <= high.celsius {
            return blend(low.rgb, high.rgb, (celsius - low.celsius) / (high.celsius - low.celsius))
        }
        return stops[stops.count - 1].rgb
    }
}

enum Motion {
    /// Shutters, air and selection: quick start, no overshoot.
    static let settle = Animation.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.5)
}

extension Font {
    /// The app's typeface. Avenir Next ships with macOS.
    static func vane(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        .custom("Avenir Next", fixedSize: size).weight(weight)
    }
}

/// Plain text action.
struct QuietButtonStyle: ButtonStyle {
    var prominent = false
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.vane(13, prominent ? .bold : .medium))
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
                    // Plain scrolling must never change the fan; it is too easy to do by accident.
                    guard event.modifierFlags.contains(.option), event.momentumPhase.isEmpty else { return event }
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
