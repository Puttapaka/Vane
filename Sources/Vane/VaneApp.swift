// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import AppKit
import SwiftUI
import VaneCore

@main
@MainActor
final class VaneAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let controller = FanController()
    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var statusBar: StatusBarController?
    private var wakeObserver: NSObjectProtocol?
    private var appWatcher: AppWatcher?
    private var stopSignals: [DispatchSourceSignal] = []

    static func main() {
        let app = NSApplication.shared
        let delegate = VaneAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        quitOtherCopies()
        setupMainMenu()
        createMainWindow()

        statusBar = StatusBarController(
            controller: controller,
            onOpenMainWindow: { [weak self] in
                self?.showMainWindow()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )

        // Wire instant menu bar sync & Dock icon visibility toggle
        controller.onMenuBarNeedsUpdate = { [weak self] in
            self?.statusBar?.updateTitle()
        }
        controller.onDockIconVisibilityChanged = { hide in
            NSApp.setActivationPolicy(hide ? .accessory : .regular)
        }
        if controller.hideDockIcon {
            NSApp.setActivationPolicy(.accessory)
        }

        // Re-sync live SMC fan state immediately after macOS wakes from sleep
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.controller.handleSystemWake()
            }
        }

        appWatcher = AppWatcher(controller: controller)
        HeatAlerts.shared.start()
        controller.onHeatHandback = { HeatAlerts.shared.send($0) }

        // Being told to stop from outside must hand the fan back too. A handler is needed, or the signal ends the app
        // at once; ignoring it instead would be inherited by the helper and the password prompt.
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number) { _ in }
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            stopSignals.append(source)
        }

        showMainWindow()
    }

    /// Two copies would fight over the fan, for example while updating. The one just opened stays.
    private func quitOtherCopies() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        for copy in NSRunningApplication.runningApplications(withBundleIdentifier: id) where copy != .current {
            copy.terminate()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // `flag` is also true when only Settings is open, so ask about the main window itself.
        if mainWindow?.isVisible != true {
            showMainWindow()
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        appWatcher?.stop()
        statusBar?.invalidate()
        controller.handleQuit()
    }

    func windowDidMiniaturize(_ notification: Notification) {
        guard mainWindow === notification.object as? NSWindow else { return }
        controller.setWindowVisible(false)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        guard mainWindow === notification.object as? NSWindow else { return }
        controller.setWindowVisible(true)
    }

    /// A closed window would still be laid out for every reading, so let it go. It is made again when needed.
    func windowWillClose(_ notification: Notification) {
        let window = notification.object as? NSWindow
        if window === mainWindow { controller.setWindowVisible(false) }
        // After this event, because the window is still busy closing.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window, !window.isVisible else { return }
            window.delegate = nil
            window.contentViewController = nil
            if window === self.mainWindow { self.mainWindow = nil }
            if window === self.settingsWindow { self.settingsWindow = nil }
        }
    }

    /// Completely covered counts as hidden, so there is no need to read the sensors as often.
    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window = mainWindow, window === notification.object as? NSWindow, window.isVisible else { return }
        controller.setWindowVisible(window.occlusionState.contains(.visible))
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if mainWindow === notification.object as? NSWindow { controller.setWindowVisible(true) }
    }

    private func createMainWindow() {
        let hosting = NSHostingController(rootView: MainWindowView(
            controller: controller,
            onOpenSettings: { [weak self] in self?.openSettingsAction() }
        ))
        let window = NSWindow(contentViewController: hosting)
        window.title = "Vane"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.setContentSize(NSSize(width: 820, height: 720))
        window.minSize = NSSize(width: 740, height: 664)
        window.center()
        window.setFrameAutosaveName("VaneMainWindow")
        window.isReleasedWhenClosed = false
        window.delegate = self
        self.mainWindow = window
    }

    private func showMainWindow() {
        if mainWindow == nil {
            createMainWindow()
        }
        if mainWindow?.isMiniaturized == true { mainWindow?.deminiaturize(nil) }
        mainWindow?.makeKeyAndOrderFront(nil)
        controller.setWindowVisible(true)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Menu Actions & Keyboard Shortcuts

    @objc private func openSettingsAction() {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(controller: controller)))
            window.title = "Settings"
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func showAboutAction() { Credit.showAboutPanel() }
    @objc private func setAutoMode() { controller.select(.auto) }
    @objc private func setSilentMode() { controller.select(.silent) }
    @objc private func setBoostMode() { controller.select(.boost) }
    @objc private func setCustomMode() { controller.select(.custom) }
    @objc private func toggleCooldownAction() { controller.triggerCooldown(seconds: 60) }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu
        let aboutItem = NSMenuItem(title: "About Vane", action: #selector(showAboutAction), keyEquivalent: "")
        aboutItem.target = self
        appMenu.addItem(aboutItem)
        appMenu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettingsAction), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Vane", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit Vane", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // Mode menu with keyboard shortcuts
        let modeMenuItem = NSMenuItem()
        mainMenu.addItem(modeMenuItem)
        let modeMenu = NSMenu(title: "Mode")
        modeMenuItem.submenu = modeMenu

        let modes: [(String, Selector, String)] = [
            ("Auto", #selector(setAutoMode), "1"),
            ("Silent", #selector(setSilentMode), "2"),
            ("Boost", #selector(setBoostMode), "3"),
            ("Custom", #selector(setCustomMode), "4")
        ]
        for (title, sel, key) in modes {
            let item = NSMenuItem(title: title, action: sel, keyEquivalent: key)
            item.target = self
            modeMenu.addItem(item)
        }
        modeMenu.addItem(.separator())
        let returnAuto = NSMenuItem(title: "Return to Auto", action: #selector(setAutoMode), keyEquivalent: "r")
        returnAuto.target = self
        modeMenu.addItem(returnAuto)
        let cooldown = NSMenuItem(title: "Cool Down for 60 Seconds", action: #selector(toggleCooldownAction), keyEquivalent: "b")
        cooldown.target = self
        modeMenu.addItem(cooldown)

        // Window menu
        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenuItem.submenu = windowMenu
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        NSApp.mainMenu = mainMenu
    }
}
