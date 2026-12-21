// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import AppKit
import SwiftUI
import VaneCore

/// Native AppKit menu bar item & popover controller.
/// Keeps idle CPU and memory footprint minimal compared to always-active SwiftUI scenes.
@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private let controller: FanController
    private let onOpenMainWindow: () -> Void
    private let onQuit: () -> Void
    private var updateTimer: Timer?

    init(
        controller: FanController,
        onOpenMainWindow: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.controller = controller
        self.onOpenMainWindow = onOpenMainWindow
        self.onQuit = onQuit
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        configureStatusItem()
        configurePopover()
        updateTitle()

        // Light coalesced UI refresh for the menu bar title only
        let timer = Timer(timeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateTitle()
            }
        }
        timer.tolerance = 0.8
        RunLoop.main.add(timer, forMode: .common)
        self.updateTimer = timer
    }

    func invalidate() {
        updateTimer?.invalidate()
        updateTimer = nil
    }

    private var lastTitle: String = ""
    private var lastIconState: Int = -1

    func updateTitle() {
        guard let button = statusItem.button else { return }
        let rpm = Int(controller.primaryRPM.rounded())
        let tempText = controller.temperatureUnit.format(controller.primaryTemperature, decimals: 0)
        let nextTitle: String
        switch controller.menuBarStyle {
        case .both:
            nextTitle = " \(rpm)  \(tempText)"
        case .rpmOnly:
            nextTitle = " \(rpm)"
        case .tempOnly:
            nextTitle = " \(tempText)"
        case .iconOnly:
            nextTitle = ""
        }
        if nextTitle != lastTitle {
            lastTitle = nextTitle
            button.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
            button.title = nextTitle
        }

        // The icon is a small vent: its vanes open with fan speed, and it is solid while Vane is in control.
        let fraction = controller.fans.first?.currentFraction ?? 0
        let isControlled = controller.mode != .auto || controller.cooldownSecondsRemaining > 0
        let state = Int((fraction * 4).rounded()) + (isControlled ? 10 : 0)
        if state != lastIconState {
            lastIconState = state
            button.image = Self.ventIcon(openness: CGFloat(fraction * 4).rounded() / 4, solid: isControlled)
        }
    }

    static func ventIcon(openness: CGFloat, solid: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 16), flipped: false) { _ in
            let frame = NSRect(x: 1.75, y: 1.75, width: 14.5, height: 12.5)
            let body = NSBezierPath(roundedRect: frame, xRadius: 3.25, yRadius: 3.25)
            body.lineWidth = 1.5
            NSColor.black.set()
            body.stroke()
            if solid {
                body.fill()
                NSGraphicsContext.current?.compositingOperation = .destinationOut
            }
            // Vanes lean further as they open.
            let lean = 0.4 + openness * 2.6
            let vanes = NSBezierPath()
            vanes.lineWidth = 1.4
            vanes.lineCapStyle = .round
            for x in [5.4, 9.0, 12.6] as [CGFloat] {
                vanes.move(to: NSPoint(x: x - lean / 2, y: 4.9))
                vanes.line(to: NSPoint(x: x + lean / 2, y: 11.1))
            }
            vanes.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Vane"
        return image
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        button.imagePosition = .imageLeading
        button.action = #selector(togglePopover(_:))
        button.target = self
    }

    private func configurePopover() {
        popover.behavior = .transient
        popover.animates = true
        popover.contentSize = PopoverView.size
        popover.delegate = self

        let content = PopoverView(
            controller: controller,
            onOpenMainWindow: { [weak self] in
                self?.popover.performClose(nil)
                self?.onOpenMainWindow()
            },
            onQuit: { [weak self] in
                self?.popover.performClose(nil)
                self?.onQuit()
            }
        )
        let hosting = NSHostingController(rootView: content)
        hosting.preferredContentSize = PopoverView.size
        popover.contentViewController = hosting
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            updateTitle()
            controller.setPopoverOpen(true)
            // Match the app, not the menu bar, which can be dark over a dark wallpaper.
            popover.appearance = NSApp.effectiveAppearance
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func popoverDidClose(_ notification: Notification) {
        controller.setPopoverOpen(false)
    }
}
