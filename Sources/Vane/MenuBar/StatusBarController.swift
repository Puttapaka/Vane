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
    private var lastIconSolid: Bool?

    func updateTitle() {
        guard let button = statusItem.button else { return }
        let rpm = Int(controller.primaryRPM.rounded())
        let tempText = controller.temperatureText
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

        // A solid fan while Vane is in control.
        let isControlled = controller.mode != .auto || controller.isCoolingDown
        if isControlled != lastIconSolid {
            lastIconSolid = isControlled
            button.image = Self.fanIcon(solid: isControlled)
        }
    }

    /// The fan from the main window, seen from above.
    static func fanIcon(solid: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 17, height: 16), flipped: false) { _ in
            NSColor.black.set()
            let center = NSPoint(x: 8.5, y: 8)
            let ring = NSBezierPath(ovalIn: NSRect(x: 1.7, y: 1.2, width: 13.6, height: 13.6))
            if solid {
                ring.fill()
                NSGraphicsContext.current?.compositingOperation = .destinationOut
            } else {
                ring.lineWidth = 1.3
                ring.stroke()
            }
            let blades = NSBezierPath()
            blades.lineWidth = 1.35
            blades.lineCapStyle = .round
            for index in 0..<7 {
                let angle = CGFloat(index) * 2 * .pi / 7
                func point(_ radius: CGFloat, _ turn: CGFloat) -> NSPoint {
                    NSPoint(x: center.x + radius * cos(angle + turn), y: center.y + radius * sin(angle + turn))
                }
                blades.move(to: point(2.3, 0))
                blades.curve(to: point(4.9, 0.62), controlPoint1: point(3.3, 0.02), controlPoint2: point(4.3, 0.25))
            }
            blades.stroke()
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
        popover.delegate = self
    }

    /// Made each time the panel opens and dropped when it closes, so a closed panel costs nothing.
    private func makePanel() -> NSViewController {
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
        hosting.preferredContentSize = PopoverView.size(for: controller)
        return hosting
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            updateTitle()
            popover.contentSize = PopoverView.size(for: controller)
            popover.contentViewController = makePanel()
            controller.setPopoverOpen(true)
            // Match the app, not the menu bar, which can be dark over a dark wallpaper.
            popover.appearance = NSApp.effectiveAppearance
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func popoverDidClose(_ notification: Notification) {
        controller.setPopoverOpen(false)
        popover.contentViewController = nil
    }
}
