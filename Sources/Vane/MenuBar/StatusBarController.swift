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

        // Air passing a part: more lines as the fan speeds up, and a solid part while Vane is in control.
        let fraction = controller.fans.first?.currentFraction ?? 0
        let isControlled = controller.mode != .auto || controller.cooldownSecondsRemaining > 0
        let state = Int((fraction * 4).rounded()) + (isControlled ? 10 : 0)
        if state != lastIconState {
            lastIconState = state
            button.image = Self.flowIcon(openness: CGFloat(fraction * 4).rounded() / 4, solid: isControlled)
        }
    }

    static func flowIcon(openness: CGFloat, solid: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 16), flipped: false) { _ in
            NSColor.black.set()
            let part = NSBezierPath(ovalIn: NSRect(x: 6.7, y: 5.7, width: 4.6, height: 4.6))
            part.lineWidth = 1.4
            if solid { part.fill() }
            part.stroke()

            let air = NSBezierPath()
            air.lineWidth = 1.3
            air.lineCapStyle = .round
            // Distance from the middle at the edges, and where the line passes the part.
            let lines: [(edge: CGFloat, middle: CGFloat)] = openness >= 0.25 ? [(3.6, 4.9), (6.5, 7.3)] : [(3.6, 4.9)]
            for line in lines {
                for side in [-1, 1] as [CGFloat] {
                    let edge = 8 + side * line.edge, middle = 8 + side * line.middle
                    air.move(to: NSPoint(x: 0.8, y: edge))
                    air.curve(to: NSPoint(x: 9, y: middle), controlPoint1: NSPoint(x: 4.6, y: edge), controlPoint2: NSPoint(x: 5.2, y: middle))
                    air.curve(to: NSPoint(x: 17.2, y: edge), controlPoint1: NSPoint(x: 12.8, y: middle), controlPoint2: NSPoint(x: 13.4, y: edge))
                }
            }
            // The line that meets the part head on.
            air.move(to: NSPoint(x: 0.8, y: 8)); air.line(to: NSPoint(x: 3.9, y: 8))
            air.move(to: NSPoint(x: 14.1, y: 8)); air.line(to: NSPoint(x: 17.2, y: 8))
            air.stroke()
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
