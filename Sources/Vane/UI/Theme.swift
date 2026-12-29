// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import AppKit
import VaneCore

/// Surfaces and ink: a photo studio, light or dark. Nothing here carries meaning by hue, which is kept for heat.
enum Skin {
    /// Middle and edge of the backdrop.
    static let studioLight = dynamic(light: 0xF3F3F2, dark: 0x34373A)
    static let studioEdge = dynamic(light: 0xCFCFCD, dark: 0x17181A)
    /// Menus, knobs, and text on ink.
    static let surface = dynamic(light: 0xFBFBFA, dark: 0x1C1E20)
    static let ink = dynamic(light: 0x1B1C1D, dark: 0xF2F3F3)
    static let inkSecondary = dynamic(light: 0x4C4E50, dark: 0xB4B7B9)
    static let line = dynamic(light: 0xB6B8B9, dark: 0x4A4D50)
    /// Empty part of a slider or bar, and a switch that is off.
    static let track = dynamic(light: 0xA9ABAD, dark: 0x5B5F63)

    static var studio: RadialGradient {
        RadialGradient(colors: [studioLight, studioEdge], center: UnitPoint(x: 0.5, y: 0.52), startRadius: 0, endRadius: 720)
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

extension Color {
    init(hex: Int) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// What heat looks like: plain metal when cool, then amber, orange and red.
enum Heat {
    struct RGB: Equatable {
        var red, green, blue: Double
        init(_ red: Double, _ green: Double, _ blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }
    }

    private static let stops: [(celsius: Double, rgb: RGB)] = [
        (34, RGB(0.70, 0.72, 0.72)),
        (46, RGB(0.87, 0.80, 0.62)),
        (55, RGB(0.93, 0.73, 0.38)),
        (65, RGB(0.94, 0.54, 0.24)),
        (76, RGB(0.88, 0.33, 0.14)),
        (92, RGB(0.73, 0.13, 0.09))
    ]

    static func color(_ celsius: Double) -> Color {
        let rgb = rgb(celsius)
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    static func gradient(from low: Double, to high: Double) -> Gradient {
        Gradient(colors: (0...14).map { color(low + (high - low) * Double($0) / 14) })
    }

    static func rgb(_ celsius: Double) -> RGB {
        guard celsius > stops[0].celsius else { return stops[0].rgb }
        for (low, high) in zip(stops, stops.dropFirst()) where celsius <= high.celsius {
            let t = (celsius - low.celsius) / (high.celsius - low.celsius)
            return RGB(
                low.rgb.red + (high.rgb.red - low.rgb.red) * t,
                low.rgb.green + (high.rgb.green - low.rgb.green) * t,
                low.rgb.blue + (high.rgb.blue - low.rgb.blue) * t
            )
        }
        return stops[stops.count - 1].rgb
    }
}

enum Motion {
    /// The Mac coming apart.
    static let open = Animation.timingCurve(0.2, 0.9, 0.25, 1.0, duration: 0.95).delay(0.15)
    /// Sliders: quick start, no overshoot.
    static let settle = Animation.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.5)
}

extension Font {
    /// The app's typeface: San Francisco, as in the rest of macOS.
    static func vane(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
}

/// Plain text action.
struct QuietButtonStyle: ButtonStyle {
    var prominent = false
    var size: CGFloat = 13
    /// Extra height above and below, for easier clicking.
    var inset: CGFloat = 4
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.vane(size, prominent ? .bold : .medium))
            .foregroundStyle(prominent || hovering ? Skin.ink : Skin.inkSecondary)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .padding(.vertical, inset)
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
