// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import Foundation
import Observation
import ServiceManagement
import IOKit.ps

/// Power-aware polling tier that scales refresh rate to match visibility.
public enum PollingTier: Sendable, Equatable {
    case active      // Main window visible
    case popover     // Menu bar popover open
    case background  // Only menu bar icon visible

    public var interval: TimeInterval {
        switch self {
        case .active: 1.5
        case .popover: 2.0
        case .background: 5.0
        }
    }

    public var leeway: DispatchTimeInterval {
        switch self {
        case .active: .milliseconds(300)
        case .popover: .milliseconds(400)
        case .background: .milliseconds(1200)
        }
    }
}

/// Central low-overhead controller coordinating SMC polling, fan modes, and history.
@Observable
@MainActor
public final class FanController {
    public private(set) var hardwareStatus: HardwareStatus = .simulated(reason: "Initializing")
    public private(set) var fans: [FanState] = []
    public private(set) var sensors: [ThermalSensor] = []
    public private(set) var history: [TelemetrySample] = []
    public private(set) var isWindowVisible: Bool = true
    public private(set) var isPopoverOpen: Bool = false
    public private(set) var isPasswordlessEnabled: Bool = false
    public private(set) var lastErrorMessage: String?

    public var mode: FanMode {
        didSet {
            guard oldValue != mode else { return }
            // What Vane chose by itself is not the user's choice, so the next launch must not start from it.
            if !isAutomating { UserDefaults.standard.set(mode.rawValue, forKey: Keys.mode) }
            onMenuBarNeedsUpdate?()
            guard !isSettingModeSilently else { return }
            heldTargets.removeAll()
            lastCurveEvalTemp = nil
            applyCurrentMode()
        }
    }

    public var customCurve: [CurvePoint] {
        didSet {
            if let index = curves.firstIndex(where: { $0.id == activeCurveID }) { curves[index].points = customCurve }
            if hasTemporaryControl {
                // Keep cooling at full speed; the edited curve takes over when it ends.
                heldTargets.removeAll()
            } else if mode == .custom {
                heldTargets.removeAll()
                applyCurveSpeed(points: customCurve)
            }
        }
    }

    public var restoreAutoOnQuit: Bool {
        didSet { UserDefaults.standard.set(restoreAutoOnQuit, forKey: Keys.restoreAutoOnQuit) }
    }

    public var showMenuBarMetrics: Bool {
        didSet {
            UserDefaults.standard.set(showMenuBarMetrics, forKey: Keys.showMenuBarMetrics)
            if !showMenuBarMetrics && menuBarStyle != .iconOnly {
                menuBarStyle = .iconOnly
            }
        }
    }

    public var temperatureUnit: TemperatureUnit {
        didSet {
            UserDefaults.standard.set(temperatureUnit.rawValue, forKey: Keys.temperatureUnit)
            onMenuBarNeedsUpdate?()
        }
    }

    public var menuBarStyle: MenuBarStyle {
        didSet {
            UserDefaults.standard.set(menuBarStyle.rawValue, forKey: Keys.menuBarStyle)
            let show = menuBarStyle != .iconOnly
            if showMenuBarMetrics != show {
                showMenuBarMetrics = show
            }
            onMenuBarNeedsUpdate?()
        }
    }

    public var curveSensorSource: CurveSensorSource {
        didSet {
            UserDefaults.standard.set(curveSensorSource.rawValue, forKey: Keys.curveSensorSource)
            if mode == .custom && followsCurve && !hasTemporaryControl {
                applyCurveSpeed(points: customCurve)
            }
        }
    }

    public var autoSafetyOverride: Bool {
        didSet { UserDefaults.standard.set(autoSafetyOverride, forKey: Keys.autoSafetyOverride) }
    }

    public var autoOnBattery: Bool {
        didSet {
            UserDefaults.standard.set(autoOnBattery, forKey: Keys.autoOnBattery)
            batteryOverride = false
            if autoOnBattery && batteryPower() == true && mode != .auto && !hasTemporaryControl {
                resetToAuto()
            }
        }
    }

    public var hideDockIcon: Bool {
        didSet {
            UserDefaults.standard.set(hideDockIcon, forKey: Keys.hideDockIcon)
            onDockIconVisibilityChanged?(hideDockIcon)
        }
    }

    // MARK: - Working by itself

    /// Modes to use while an app is open. When several are open, the first in the list wins.
    public var appRules: [AppRule] {
        didSet {
            save(appRules, Keys.appRules)
            updateAutomation()
        }
    }

    public var quietHours: QuietHours {
        didSet {
            save(quietHours, Keys.quietHours)
            updateAutomation()
        }
    }

    /// What applies right now, even if the user has since chosen something else.
    private var automation: Automation?
    /// How the fan was run before. Nil once the user, the battery or heat has overruled the automation.
    private var beforeAutomation: Baseline?
    /// What Vane is doing by itself at the moment.
    public var activeAutomation: Automation? { beforeAutomation == nil ? nil : automation }
    private var isAutomating = false
    private var runningApps: Set<String> = []
    /// Replaced in tests.
    var clock: () -> Date = Date.init

    private struct Baseline {
        let mode: FanMode
        let held: [Int: Double]
        let othersFollowCurve: Bool
    }

    // MARK: - Saved curves

    public private(set) var curves: [SavedCurve] {
        didSet { save(curves, Keys.curves) }
    }
    public private(set) var activeCurveID: UUID {
        didSet { UserDefaults.standard.set(activeCurveID.uuidString, forKey: Keys.activeCurve) }
    }

    // MARK: - Fan check, busy apps and the day

    public private(set) var fanCheck: FanCheck?
    public private(set) var lastFanCheck: FanCheckResult? {
        didSet { if let lastFanCheck { save(lastFanCheck, Keys.fanCheck) } }
    }
    public private(set) var busyApps: [BusyApp] = []
    public private(set) var day: [DayMinute] = []
    private var dayHistory: DayHistory
    private let busyAppsReader = BusyApps()
    private var lastAppLook: Date = .distantPast

    /// The speed a cool down or fan check needs right now. Until it ends, nothing else may change the fan.
    private var temporaryFraction: Double? { cooldownSecondsRemaining > 0 ? 1 : fanCheck?.fraction }
    private var hasTemporaryControl: Bool { temporaryFraction != nil }

    /// Called when heat makes Vane hand the fan back.
    public var onHeatHandback: ((String) -> Void)?

    /// Instant UI sync callbacks wired by the app delegate (avoids polling delay).
    public var onMenuBarNeedsUpdate: (() -> Void)?
    public var onDockIconVisibilityChanged: ((Bool) -> Void)?

    public private(set) var cooldownSecondsRemaining: Int = 0 {
        didSet { onMenuBarNeedsUpdate?() }
    }
    public private(set) var safetyTriggeredMessage: String?
    public private(set) var launchAtLoginEnabled: Bool = false

    /// False when this Mac's sensors cannot be read. Nothing may be decided from `primaryTemperature` then.
    public var hasTemperatures: Bool { !sensors.isEmpty }

    /// The hottest reading. Without readings this is a neutral value, used only to pick a colour.
    public var primaryTemperature: Double {
        sensors.map(\.celsius).max() ?? 42
    }

    /// The hottest reading as text, or a dash when there is none.
    public var temperatureText: String {
        hasTemperatures ? temperatureUnit.format(primaryTemperature, decimals: 0) : "–"
    }

    /// Silent and Custom work from temperature, so they need a reading.
    public func canUse(_ mode: FanMode) -> Bool {
        hasTemperatures || mode == .auto || mode == .boost
    }

    /// True while fan access is being added, updated or removed, including the time the password prompt is open.
    public private(set) var isChangingAccess = false
    /// The installed helper came with a different version of Vane.
    public private(set) var isHelperOutdated = false

    /// Temperature currently driving the custom fan curve based on user selection.
    public var curveControlTemperature: Double {
        switch curveSensorSource {
        case .peak: primaryTemperature
        case .cpu: sensors.first(where: { $0.id == "cpu" })?.celsius ?? primaryTemperature
        case .gpu: sensors.first(where: { $0.id == "gpu" })?.celsius ?? primaryTemperature
        case .soc: sensors.first(where: { $0.id == "soc" })?.celsius ?? primaryTemperature
        }
    }

    public var primaryRPM: Double {
        guard !fans.isEmpty else { return 0 }
        return fans.map(\.currentRPM).reduce(0, +) / Double(fans.count)
    }

    /// True when the speed was set by hand rather than by a mode or curve.
    public var isHoldingSpeed: Bool { manualOverrideActive }

    /// One plain sentence describing what the fan is doing and why.
    public var fanActivityLabel: String {
        let noun = fans.count > 1 ? "fans" : "fan"
        if cooldownSecondsRemaining > 0 {
            return "Cooling at full speed, \(cooldownSecondsRemaining) s left"
        }
        if let fanCheck { return "Checking the \(noun), step \(fanCheck.step + 1) of \(FanCheck.steps.count)" }
        guard let fan = fans.first else { return mode.summary }
        if mode == .auto {
            return fan.currentRPM < 200 ? "macOS will start \(fans.count > 1 ? "them" : "it") when needed" : "macOS is controlling the \(noun)"
        }
        if manualOverrideActive && heldTargets[fan.id] == nil { return "Holding another fan by hand" }
        let target = "\(Int(fan.targetRPM.rounded()).formatted(.number)) rpm"
        let delta = fan.targetRPM - fan.currentRPM
        if delta > 180 { return "Speeding up to \(target)" }
        if delta < -180 { return "Slowing down to \(target)" }
        if manualOverrideActive { return "Holding at \(target)" }
        switch mode {
        case .auto, .boost: return "Running at full speed"
        case .silent: return "Keeping quiet at \(target)"
        case .custom: return "Following your curve at \(target)"
        }
    }

    public var thermalBand: ThermalBand {
        ThermalBand.from(celsius: primaryTemperature)
    }

    public var pollingTier: PollingTier {
        if isWindowVisible || hasTemporaryControl { return .active }
        if isPopoverOpen { return .popover }
        return .background
    }

    private enum Keys {
        static let mode = "vane.mode"
        /// Used up to version 1.1, which had a single curve.
        static let curve = "vane.customCurve"
        static let curves = "vane.curves"
        static let activeCurve = "vane.activeCurve"
        static let appRules = "vane.appRules"
        static let quietHours = "vane.quietHours"
        static let fanCheck = "vane.fanCheck"
        static let restoreAutoOnQuit = "vane.restoreAutoOnQuit"
        static let showMenuBarMetrics = "vane.showMenuBarMetrics"
        static let temperatureUnit = "vane.temperatureUnit"
        static let menuBarStyle = "vane.menuBarStyle"
        static let curveSensorSource = "vane.curveSensorSource"
        static let autoSafetyOverride = "vane.autoSafetyOverride"
        static let autoOnBattery = "vane.autoOnBattery"
        static let hideDockIcon = "vane.hideDockIcon"
    }

    private let smc: any FanHardware
    private let writer: any FanWriting
    private let writeQueue = DispatchQueue(label: "com.vane.smc.write", qos: .userInitiated)
    private var ringBuffer = RingBuffer<TelemetrySample>(capacity: 120)
    private var timer: DispatchSourceTimer?
    private var cooldownTimer: DispatchSourceTimer?
    private var simTick: Double = 0
    /// VANE_PREVIEW_HEAT adds degrees to simulated readings, for checking hot states.
    private let previewHeat = Double(ProcessInfo.processInfo.environment["VANE_PREVIEW_HEAT"] ?? "") ?? 0
    private var lastCurveWriteTime: Date = .distantPast
    private var lastCurveEvalTemp: Double?
    private var lastWrittenTargets: [Int: Double] = [:]
    private var isSettingModeSilently: Bool = false
    private var heldTargets: [Int: Double] = [:]
    private var manualOverrideActive: Bool { !heldTargets.isEmpty }
    /// With one fan held by hand, whether the others keep following the curve. False if macOS was running them.
    private var othersFollowCurve = false
    private var followsCurve: Bool { heldTargets.isEmpty || othersFollowCurve }
    private var failedSensorReads = 0
    /// Shortest time between automatic speed changes.
    var curveInterval: TimeInterval = 6
    /// Set while handling something the user did. Only those writes may ask for a password.
    private var isUserAction = false
    private var lastUserAction: Date = .distantPast
    private let refusals = Refusals()
    private let pending = PendingWrites()
    /// Readings in a row in which a fan Vane should be holding was not held.
    private var droppedReadings: [Int: Int] = [:]
    private var lastReapply: Date = .distantPast
    /// The last error that came from changing the speed. Cleared once a change works again.
    private var lastWriteError: String?
    private var cooldownGeneration = 0
    private var batteryOverride = false
    private let batteryPower: () -> Bool?

    public convenience init() {
        self.init(batteryPower: Self.isOnBatteryPower, hardware: SMCClient(), writer: PrivilegedWriter(), dayURL: DayHistory.defaultURL)
    }

    init(
        batteryPower: @escaping () -> Bool?,
        simulate: Bool = false,
        hardware: any FanHardware = SMCClient(),
        writer: any FanWriting = PrivilegedWriter(),
        dayURL: URL? = nil
    ) {
        self.batteryPower = batteryPower
        self.smc = hardware
        self.writer = writer
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: Keys.mode), let saved = FanMode(rawValue: raw) {
            self.mode = saved
        } else {
            self.mode = .auto
        }

        func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
            defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
        }
        var savedCurves = (load([SavedCurve].self, Keys.curves) ?? []).filter { $0.points.count >= 2 }
        if savedCurves.isEmpty {
            let old = load([CurvePoint].self, Keys.curve).flatMap { $0.count >= 2 ? $0 : nil }
            savedCurves = [SavedCurve(name: "My curve", points: old ?? ThermalCurve.defaultPoints)]
        }
        let activeID = defaults.string(forKey: Keys.activeCurve).flatMap(UUID.init(uuidString:))
        let active = savedCurves.first { $0.id == activeID } ?? savedCurves[0]
        self.curves = savedCurves
        self.activeCurveID = active.id
        self.customCurve = active.points
        self.appRules = load([AppRule].self, Keys.appRules) ?? []
        self.quietHours = load(QuietHours.self, Keys.quietHours) ?? QuietHours()
        self.lastFanCheck = load(FanCheckResult.self, Keys.fanCheck)
        let isPreview = ProcessInfo.processInfo.environment["VANE_PREVIEW"] != nil
        var savedDay = DayHistory(url: isPreview ? nil : dayURL)
        if isPreview { savedDay.fillWithSample(now: Date()) }
        self.dayHistory = savedDay
        self.day = savedDay.minutes

        if defaults.object(forKey: Keys.restoreAutoOnQuit) == nil {
            self.restoreAutoOnQuit = true
        } else {
            self.restoreAutoOnQuit = defaults.bool(forKey: Keys.restoreAutoOnQuit)
        }

        let initialShowMetrics: Bool
        if defaults.object(forKey: Keys.showMenuBarMetrics) == nil {
            initialShowMetrics = true
        } else {
            initialShowMetrics = defaults.bool(forKey: Keys.showMenuBarMetrics)
        }
        self.showMenuBarMetrics = initialShowMetrics

        if let rawUnit = defaults.string(forKey: Keys.temperatureUnit), let saved = TemperatureUnit(rawValue: rawUnit) {
            self.temperatureUnit = saved
        } else {
            self.temperatureUnit = .celsius
        }

        if let rawStyle = defaults.string(forKey: Keys.menuBarStyle), let saved = MenuBarStyle(rawValue: rawStyle) {
            self.menuBarStyle = saved
        } else {
            self.menuBarStyle = initialShowMetrics ? .both : .iconOnly
        }

        if let rawSource = defaults.string(forKey: Keys.curveSensorSource), let saved = CurveSensorSource(rawValue: rawSource) {
            self.curveSensorSource = saved
        } else {
            self.curveSensorSource = .peak
        }

        if defaults.object(forKey: Keys.autoSafetyOverride) == nil {
            self.autoSafetyOverride = true
        } else {
            self.autoSafetyOverride = defaults.bool(forKey: Keys.autoSafetyOverride)
        }

        self.autoOnBattery = defaults.bool(forKey: Keys.autoOnBattery)
        self.hideDockIcon = defaults.bool(forKey: Keys.hideDockIcon)

        self.launchAtLoginEnabled = SMAppService.mainApp.status == .enabled
        self.isPasswordlessEnabled = writer.isPasswordlessInstalled
        self.isHelperOutdated = writer.isHelperOutdated
        if simulate {
            loadSimulatedHardware()
            return
        }
        bootstrapHardware()
        // Silent and Custom re-apply on the next sample; Boost needs an explicit push.
        if mode == .boost { applyCurrentMode() }
        // A fan still held here was left behind, for example by a crash during a cool down. In Auto, macOS runs it.
        if mode == .auto, isPasswordlessEnabled, fans.contains(where: \.isManual) { applyCurrentMode() }
        startTimer()
    }

    /// Firmware can clear manual control during sleep. Refresh telemetry and
    /// run safety checks before restoring the latest request, even on a late wake.
    public func handleSystemWake() {
        lastCurveEvalTemp = nil
        lastWrittenTargets.removeAll()
        sample(restoringAfterWake: true)
        onMenuBarNeedsUpdate?()
    }

    private static func isOnBatteryPower() -> Bool? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let typeRef = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else {
            return nil
        }
        return (typeRef as String) == kIOPSBatteryPowerValue
    }

    public func toggleLaunchAtLogin(_ enabled: Bool) {
        lastErrorMessage = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginEnabled = SMAppService.mainApp.status == .enabled
        } catch {
            launchAtLoginEnabled = SMAppService.mainApp.status == .enabled
            lastErrorMessage = "To open Vane at login, move it to the Applications folder first."
        }
    }

    /// Chooses a mode from the UI. Ends any cooldown, and re-engages the curve if a speed was held by hand.
    public func select(_ newMode: FanMode) {
        guard canUse(newMode) else { return }
        beginUserAction()
        defer { isUserAction = false }
        beforeAutomation = nil
        stopTemporaryControl()
        heldTargets.removeAll()
        lastCurveEvalTemp = nil
        safetyTriggeredMessage = nil
        batteryOverride = autoOnBattery && newMode != .auto && batteryPower() == true
        if newMode == .auto {
            resetToAuto()
        } else if mode == newMode {
            applyCurrentMode()
        } else {
            mode = newMode
        }
    }

    /// Triggers a 60-second maximum cooling burst, then restores the previous mode automatically.
    public func triggerCooldown(seconds: Int = 60) {
        if cooldownSecondsRemaining > 0 {
            cancelCooldown(restorePrevious: true)
            return
        }
        guard seconds > 0 else { return }
        fanCheck = nil
        beginUserAction()
        defer { isUserAction = false }
        cooldownGeneration += 1
        let generation = cooldownGeneration
        cooldownSecondsRemaining = seconds
        safetyTriggeredMessage = nil
        setAllFans(fraction: 1.0, switchToCustom: false)
        rescheduleTimer()

        cooldownTimer?.cancel()
        let ct = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "com.vane.cooldown", qos: .utility))
        ct.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(150))
        ct.setEventHandler { @Sendable [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.cooldownGeneration == generation else { return }
                if self.cooldownSecondsRemaining <= 1 {
                    self.cancelCooldown(restorePrevious: true)
                } else {
                    self.cooldownSecondsRemaining -= 1
                }
            }
        }
        ct.resume()
        cooldownTimer = ct
    }

    public func cancelCooldown(restorePrevious: Bool) {
        cooldownGeneration += 1
        cooldownTimer?.cancel()
        cooldownTimer = nil
        cooldownSecondsRemaining = 0
        if restorePrevious {
            resumeMode()
        }
        rescheduleTimer()
    }

    /// After a cool down or fan check. The mode itself never changed, so only its speed needs setting again.
    private func resumeMode() {
        if manualOverrideActive {
            restoreHeldTargets()
        } else {
            lastCurveEvalTemp = nil
            applyCurrentMode()
        }
    }

    private func stopTemporaryControl() {
        fanCheck = nil
        if cooldownSecondsRemaining > 0 { cancelCooldown(restorePrevious: false) }
    }

    // MARK: - Fan check

    /// Runs the fan at three speeds, then goes back to what it was doing.
    public func startFanCheck() {
        guard fanCheck == nil, !fans.isEmpty else { return }
        beginUserAction()
        defer { isUserAction = false }
        lastErrorMessage = nil
        stopTemporaryControl()
        let check = FanCheck(stepStarted: clock())
        fanCheck = check
        runFans(atFraction: check.fraction)
        rescheduleTimer()
    }

    public func stopFanCheck() {
        guard fanCheck != nil else { return }
        fanCheck = nil
        resumeMode()
        rescheduleTimer()
    }

    private func advanceFanCheck() {
        guard var check = fanCheck else { return }
        if hasTemperatures && primaryTemperature >= 92 {
            stopFanCheck()
            lastErrorMessage = "Your Mac got too hot, so Vane stopped the fan check. Try again when it has cooled."
            return
        }
        if !pending.fans.isEmpty {
            // Still waiting, perhaps for a password. That is not the fan's fault.
            check.stepStarted = clock()
            fanCheck = check
            return
        }
        let step = check.step
        if let result = check.advance(fans: fans, now: clock()) {
            lastFanCheck = result
            stopFanCheck()
            return
        }
        fanCheck = check
        if check.step != step { runFans(atFraction: check.fraction) }
    }

    // MARK: - Working by itself

    /// The bundle identifiers of all open apps.
    public func setRunningApps(_ ids: Set<String>) {
        guard ids != runningApps else { return }
        runningApps = ids
        updateAutomation()
    }

    /// Without fan access an automatic change could only end in a password request nobody asked for.
    public var canAutomate: Bool { hardwareStatus.isSimulated || isPasswordlessEnabled }

    private func wantedAutomation() -> Automation? {
        guard canAutomate else { return nil }
        // The battery setting is about saving power, so it comes first.
        if autoOnBattery && batteryPower() == true { return nil }
        if let rule = appRules.first(where: { runningApps.contains($0.id) && canUse($0.mode) }) { return .app(rule) }
        if quietHours.isOn, canUse(.silent), quietHours.contains(clock()) { return .quietHours(quietHours) }
        return nil
    }

    private func updateAutomation() {
        // A cool down or fan check finishes first; the next reading picks this up.
        guard !hasTemporaryControl else { return }
        let next = wantedAutomation()
        guard next != automation else { return }
        if next != nil && beforeAutomation == nil {
            beforeAutomation = Baseline(mode: mode, held: heldTargets, othersFollowCurve: othersFollowCurve)
        }
        automation = next
        if let next {
            changeMode(to: next.mode)
        } else if let before = beforeAutomation {
            beforeAutomation = nil
            if before.held.isEmpty {
                changeMode(to: before.mode)
            } else {
                isAutomating = true
                isSettingModeSilently = true
                mode = before.mode
                isSettingModeSilently = false
                isAutomating = false
                heldTargets = before.held
                othersFollowCurve = before.othersFollowCurve
                restoreHeldTargets()
            }
        }
    }

    private func changeMode(to newMode: FanMode) {
        isAutomating = true
        defer { isAutomating = false }
        heldTargets.removeAll()
        lastCurveEvalTemp = nil
        if mode == newMode { applyCurrentMode() } else { mode = newMode }
    }

    // MARK: - Saved curves

    /// Shows a curve, and runs it if Custom is on.
    public func chooseCurve(_ id: UUID) {
        guard id != activeCurveID, let curve = curves.first(where: { $0.id == id }) else { return }
        activeCurveID = id
        customCurve = curve.points
    }

    /// Chooses a curve and lets it run the fan.
    public func useCurve(_ id: UUID) {
        chooseCurve(id)
        select(.custom)
    }

    /// Adds a copy of the current curve and chooses it.
    public func addCurve() {
        guard curves.count < SavedCurve.most else { return }
        let names = Set(curves.map(\.name))
        let number = (2...).first { !names.contains("Curve \($0)") } ?? 2
        let curve = SavedCurve(name: "Curve \(number)", points: customCurve)
        curves.append(curve)
        activeCurveID = curve.id
    }

    public func renameCurve(_ id: UUID, to name: String) {
        guard let index = curves.firstIndex(where: { $0.id == id }) else { return }
        curves[index].name = String(name.prefix(24))
    }

    public func removeCurve(_ id: UUID) {
        guard curves.count > 1, let index = curves.firstIndex(where: { $0.id == id }) else { return }
        if id == activeCurveID { chooseCurve(curves[index == 0 ? 1 : index - 1].id) }
        curves.removeAll { $0.id == id }
    }

    /// Adds fan access, or replaces an outdated helper.
    public func enablePasswordlessControl() {
        changeAccess({ try $0.installPasswordlessHelper() })
    }

    public func disablePasswordlessControl() {
        let fanIDs = fans.map(\.id)
        changeAccess({ try $0.uninstallPasswordlessHelper(handingBack: fanIDs) }) { controller in
            controller.stopControlling(message: nil)
        }
    }

    /// Runs off the main thread, because it waits for the user to answer a password prompt.
    private func changeAccess(
        _ change: @escaping @Sendable (any FanWriting) throws -> Void,
        then finish: (@MainActor @Sendable (FanController) -> Void)? = nil
    ) {
        guard !isChangingAccess else { return }
        isChangingAccess = true
        lastErrorMessage = nil
        let writer = self.writer
        writeQueue.async { [weak self] in
            var message: String?
            var succeeded = false
            do {
                try change(writer)
                succeeded = true
            } catch PrivilegedWriter.WriteError.authorizationCancelled {
                // The user chose Cancel. Nothing changed and there is nothing to explain.
            } catch {
                message = error.localizedDescription
            }
            let done = succeeded
            let text = message
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isChangingAccess = false
                self.refreshAccess()
                if let text { self.lastErrorMessage = text }
                if done { finish?(self) }
            }
        }
    }

    private func refreshAccess() {
        isPasswordlessEnabled = writer.isPasswordlessInstalled
        isHelperOutdated = writer.isHelperOutdated
    }

    /// Shows Auto without writing to the fan, for when Vane has no access and macOS is in charge.
    private func stopControlling(message: String?) {
        beforeAutomation = nil
        fanCheck = nil
        cancelCooldown(restorePrevious: false)
        heldTargets.removeAll()
        lastWrittenTargets.removeAll()
        droppedReadings.removeAll()
        batteryOverride = false
        isSettingModeSilently = true
        mode = .auto
        isSettingModeSilently = false
        for idx in fans.indices { fans[idx].isManual = false }
        lastErrorMessage = message
    }

    public func setWindowVisible(_ visible: Bool) {
        guard isWindowVisible != visible else { return }
        isWindowVisible = visible
        rescheduleTimer()
        if visible {
            refreshAccess()
            sample()
        }
    }

    public func setPopoverOpen(_ open: Bool) {
        guard isPopoverOpen != open else { return }
        isPopoverOpen = open
        rescheduleTimer()
        if open {
            sample()
        }
    }

    private func beginUserAction() {
        isUserAction = true
        lastUserAction = Date()
    }

    /// Call before holding a fan: remembers what the fans that are not held should keep doing.
    private func noteFansBeforeHolding() {
        if heldTargets.isEmpty {
            othersFollowCurve = mode != .auto && hasTemperatures
        }
    }

    private func restoreHeldTargets() {
        for idx in fans.indices {
            let id = fans[idx].id
            if let rpm = heldTargets[id] {
                applyHeldTarget(rpm, at: idx)
            } else if fans[idx].isManual && !othersFollowCurve {
                fans[idx].isManual = false
                if case .liveSMC = hardwareStatus { writeHardwareAuto(fanID: id) }
            }
        }
        if othersFollowCurve { applyCurveSpeed(points: customCurve) }
    }

    private func applyHeldTarget(_ rpm: Double, at idx: Int) {
        let clamped = fans[idx].clamp(rpm)
        let id = fans[idx].id
        heldTargets[id] = clamped
        fans[idx].targetRPM = clamped
        fans[idx].isManual = true
        if case .liveSMC = hardwareStatus {
            writeHardwareTarget(fanID: id, rpm: clamped)
        }
    }

    /// Sets a manual target RPM for a specific fan (or all fans when `fanIndex` is nil).
    public func setTargetRPM(_ rpm: Double, forFan fanIndex: Int?) {
        beginUserAction()
        defer { isUserAction = false }
        lastErrorMessage = nil
        beforeAutomation = nil
        stopTemporaryControl()
        safetyTriggeredMessage = nil
        noteFansBeforeHolding()
        let targets: [Int]
        if let idx = fanIndex, fans.indices.contains(idx) {
            targets = [idx]
        } else {
            targets = Array(fans.indices)
        }

        for idx in targets {
            applyHeldTarget(rpm, at: idx)
        }

        batteryOverride = autoOnBattery && batteryPower() == true
        if mode == .auto || mode == .silent || mode == .boost {
            // Keep mode honest when user drags a dial manually without re-triggering curve write.
            isSettingModeSilently = true
            mode = .custom
            isSettingModeSilently = false
        }
    }

    /// Sets all fans to a normalized speed fraction [0, 1].
    public func setAllFans(fraction: Double, switchToCustom: Bool = true) {
        lastErrorMessage = nil
        if switchToCustom {
            beginUserAction()
            beforeAutomation = nil
            stopTemporaryControl()
            noteFansBeforeHolding()
            batteryOverride = autoOnBattery && batteryPower() == true
        }
        if switchToCustom {
            for idx in fans.indices { applyHeldTarget(fans[idx].rpm(forFraction: fraction), at: idx) }
        } else {
            runFans(atFraction: fraction)
        }
        if switchToCustom && (mode == .auto || mode == .silent || mode == .boost) {
            isSettingModeSilently = true
            mode = .custom
            isSettingModeSilently = false
        }
        if switchToCustom { isUserAction = false }
    }

    private func runFans(atFraction fraction: Double) {
        for idx in fans.indices {
            let target = fans[idx].rpm(forFraction: fraction)
            fans[idx].targetRPM = target
            fans[idx].isManual = true
            if case .liveSMC = hardwareStatus {
                writeHardwareTarget(fanID: fans[idx].id, rpm: target)
            }
        }
    }

    public func resetToAuto() {
        beforeAutomation = nil
        stopTemporaryControl()
        batteryOverride = false
        if mode == .auto {
            applyCurrentMode()
        } else {
            mode = .auto
        }
    }

    public func updateCurvePoint(id: Int, temperature: Double, fanFraction: Double) {
        customCurve = ThermalCurve.moving(id, toTemperature: temperature, fanFraction: fanFraction, in: customCurve)
    }

    public func resetCurveToDefault() {
        customCurve = ThermalCurve.defaultPoints
    }

    public func handleQuit() {
        cooldownGeneration += 1
        cooldownTimer?.cancel()
        cooldownTimer = nil
        timer?.cancel()
        timer = nil
        writer.stopAsking() // Otherwise quitting would wait for an open password prompt.
        writeQueue.sync {} // Let any pending speed change land first, so it cannot undo the hand-back.
        // A cool-down started from Auto also holds the fan, so check for that as well as the mode.
        let isControlling = mode != .auto || hasTemporaryControl
        dayHistory.finish()
        if restoreAutoOnQuit, isControlling, case .liveSMC = hardwareStatus {
            for fan in fans {
                try? writer.setAuto(fanIndex: fan.id)
            }
        }
        smc.close()
    }

    /// Waits for queued fan changes to reach the writer. For tests.
    func finishWrites() async {
        await withCheckedContinuation { done in
            writeQueue.async { Task { @MainActor in done.resume() } }
        }
        await Task.yield()
    }

    // MARK: - Private

    private func bootstrapHardware() {
        // VANE_PREVIEW=1 to 4 runs with that many simulated fans and never touches hardware.
        if let raw = ProcessInfo.processInfo.environment["VANE_PREVIEW"], let count = Int(raw), count > 0 {
            hardwareStatus = .simulated(reason: "Preview requested")
            loadSimulatedHardware()
            if count == 1 { fans.removeLast() }
            for id in fans.count..<max(fans.count, min(count, 4)) {
                fans.append(FanState(id: id, label: "Fan \(id + 1)", currentRPM: 1500, targetRPM: 1500, minRPM: 1200, maxRPM: 5800, isManual: false))
            }
            recordSample()
            return
        }
        do {
            try smc.open()
            let detectedFans = smc.readFans()
            if !detectedFans.isEmpty {
                hardwareStatus = .liveSMC
                fans = detectedFans
                sensors = smc.readThermalSensors()
                recordSample()
                return
            } else {
                hardwareStatus = .simulated(reason: "No controllable fan detected")
            }
        } catch {
            hardwareStatus = .simulated(reason: "SMC unavailable")
        }

        loadSimulatedHardware()
        recordSample()
    }

    private func loadSimulatedHardware() {
        fans = [
            FanState(id: 0, label: "Left fan", currentRPM: 1480, targetRPM: 1480, minRPM: 1200, maxRPM: 5800, isManual: false),
            FanState(id: 1, label: "Right fan", currentRPM: 1520, targetRPM: 1520, minRPM: 1200, maxRPM: 5800, isManual: false)
        ]
        sensors = defaultSimulatedSensors()
    }

    private func defaultSimulatedSensors() -> [ThermalSensor] {
        [
            ThermalSensor(id: "cpu", label: "CPU", celsius: 48.0, maxNominal: 105),
            ThermalSensor(id: "gpu", label: "GPU", celsius: 44.5, maxNominal: 100),
            ThermalSensor(id: "soc", label: "SoC", celsius: 45.2, maxNominal: 100),
            ThermalSensor(id: "battery", label: "Battery", celsius: 31.8, maxNominal: 50)
        ]
    }

    /// Appends the current reading. History only ever contains real readings.
    private func recordSample() {
        guard hasTemperatures else { return }
        let avgFrac = fans.isEmpty ? 0 : fans.map(\.currentFraction).reduce(0, +) / Double(fans.count)
        ringBuffer.append(
            TelemetrySample(
                timestamp: Date(),
                maxTemp: primaryTemperature,
                averageRPM: primaryRPM,
                averageFraction: avgFrac
            )
        )
        history = ringBuffer.elements()
        if dayHistory.add(temperature: primaryTemperature, rpm: primaryRPM, app: busyApps.first, at: Date()) {
            day = dayHistory.minutes
        }
    }

    /// Often while someone may be looking, rarely otherwise.
    private func lookAtApps() {
        let now = Date()
        guard now.timeIntervalSince(lastAppLook) >= (isWindowVisible ? 2.5 : 30) else { return }
        lastAppLook = now
        busyAppsReader.look { [weak self] apps in
            Task { @MainActor [weak self] in
                guard let self, apps != self.busyApps else { return }
                self.busyApps = apps
            }
        }
    }

    private func startTimer() {
        let queue = DispatchQueue(label: "com.vane.polling", qos: .utility)
        let source = DispatchSource.makeTimerSource(queue: queue)
        let tier = pollingTier
        source.schedule(deadline: .now() + tier.interval, repeating: tier.interval, leeway: tier.leeway)
        source.setEventHandler { @Sendable [weak self] in
            Task { @MainActor [weak self] in
                self?.sample()
            }
        }
        source.resume()
        self.timer = source
    }

    private func rescheduleTimer() {
        guard let timer else { return }
        let tier = pollingTier
        timer.schedule(deadline: .now() + tier.interval, repeating: tier.interval, leeway: tier.leeway)
    }

    func sample(restoringAfterWake: Bool = false) {
        var lostTemperatures = false
        if case .liveSMC = hardwareStatus {
            let changing = pending.fans
            var liveFans = smc.readFans()
            for idx in liveFans.indices {
                let id = liveFans[idx].id
                if changing.contains(id), let known = fans.first(where: { $0.id == id }) {
                    // A change is on its way, so the hardware still has the old request.
                    liveFans[idx].targetRPM = known.targetRPM
                    liveFans[idx].isManual = known.isManual
                }
                let isDropped = lastWrittenTargets[id] != nil && !liveFans[idx].isManual
                droppedReadings[id] = isDropped ? droppedReadings[id, default: 0] + 1 : 0
            }
            if !liveFans.isEmpty {
                fans = liveFans
            }
            let liveSensors = smc.readThermalSensors()
            if !liveSensors.isEmpty {
                sensors = liveSensors
                failedSensorReads = 0
            } else if hasTemperatures {
                // Ride out a brief glitch, but never keep acting on an old temperature.
                failedSensorReads += 1
                if failedSensorReads >= 3 {
                    sensors = []
                    lostTemperatures = true
                }
            }
        } else {
            if restoringAfterWake {
                // Simulate firmware dropping manual targets during sleep.
                for idx in fans.indices {
                    fans[idx].isManual = false
                    fans[idx].targetRPM = fans[idx].minRPM
                }
            }
            stepSimulation()
        }

        advanceFanCheck()
        updateAutomation()

        // Optional battery saver: hand back to Auto automatically when unplugged.
        if autoOnBattery, let onBattery = batteryPower() {
            if !onBattery { batteryOverride = false }
            if onBattery && !batteryOverride && mode != .auto && !hasTemporaryControl {
                resetToAuto()
            }
        }

        // Without a temperature nothing here can respond to heat, so macOS has to.
        if !hasTemperatures && !hasTemporaryControl
            && (mode == .silent || (mode == .custom && (followsCurve || lostTemperatures))) {
            resetToAuto()
        }

        // Safety override: if peak temp hits 92°C during low manual/silent control, restore Auto.
        if autoSafetyOverride && hasTemperatures && primaryTemperature >= 92 && mode != .auto && mode != .boost && !hasTemporaryControl {
            safetyTriggeredMessage = "Reached \(temperatureUnit.format(primaryTemperature, decimals: 0)), so Vane handed the fan back to macOS."
            resetToAuto()
            if let safetyTriggeredMessage { onHeatHandback?(safetyTriggeredMessage) }
        } else if primaryTemperature < 82 {
            safetyTriggeredMessage = nil
        }

        // Take control back if macOS dropped it or a change failed. Two readings in a row, so one glitch is ignored.
        let isDropped = droppedReadings.values.contains { $0 >= 2 }
            && Date().timeIntervalSince(lastReapply) > curveInterval

        if restoringAfterWake || isDropped {
            lastReapply = Date()
            droppedReadings.removeAll()
            if let temporaryFraction {
                runFans(atFraction: temporaryFraction)
            } else if manualOverrideActive {
                restoreHeldTargets()
            } else if mode != .auto {
                applySpeeds()
            }
        } else if mode == .custom && followsCurve && !hasTemporaryControl && Date().timeIntervalSince(lastCurveWriteTime) > curveInterval {
            applyCurveSpeed(points: customCurve, useHysteresis: true)
        } else if mode == .silent && !manualOverrideActive && !hasTemporaryControl && Date().timeIntervalSince(lastCurveWriteTime) > curveInterval {
            applyCurveSpeed(points: ThermalCurve.silentPoints, useHysteresis: true)
        }

        lookAtApps()
        recordSample()
    }

    private func stepSimulation() {
        simTick += 0.35
        let ambient = 46.0 + previewHeat + sin(simTick * 0.45) * 4.5 + cos(simTick * 0.19) * 2.5

        // Calculate cooling influence from fan speed
        let avgFrac = fans.isEmpty ? 0 : fans.map(\.currentFraction).reduce(0, +) / Double(fans.count)
        let coolingOffset = avgFrac * 14.0
        let cpu = max(34, min(94, ambient + 6.0 - coolingOffset + sin(simTick * 0.8) * 1.4))
        let gpu = max(32, min(89, ambient + 2.0 - coolingOffset * 0.85 + cos(simTick * 0.6) * 1.1))
        let soc = max(33, min(90, (cpu + gpu) * 0.5))
        let battery = max(27, min(42, 31.2 + (cpu - 45) * 0.12))

        sensors = [
            ThermalSensor(id: "cpu", label: "CPU", celsius: cpu, maxNominal: 105),
            ThermalSensor(id: "gpu", label: "GPU", celsius: gpu, maxNominal: 100),
            ThermalSensor(id: "soc", label: "SoC", celsius: soc, maxNominal: 100),
            ThermalSensor(id: "battery", label: "Battery", celsius: battery, maxNominal: 50)
        ]

        for idx in fans.indices {
            if mode == .auto && !fans[idx].isManual {
                let autoFrac = ThermalCurve.evaluate(temperature: cpu, points: ThermalCurve.silentPoints)
                fans[idx].targetRPM = fans[idx].rpm(forFraction: autoFrac)
            }
            // Smooth physical inertia toward target RPM
            let delta = fans[idx].targetRPM - fans[idx].currentRPM
            let step = delta * 0.28 + (idx == 1 ? 8 : -8) * sin(simTick * 1.3)
            fans[idx].currentRPM = max(fans[idx].minRPM * 0.9, min(fans[idx].maxRPM, fans[idx].currentRPM + step))
        }
    }

    private func applyCurrentMode() {
        lastErrorMessage = nil
        applySpeeds()
    }

    private func applySpeeds() {
        switch mode {
        case .auto:
            for idx in fans.indices {
                fans[idx].isManual = false
                if case .liveSMC = hardwareStatus {
                    writeHardwareAuto(fanID: fans[idx].id)
                }
            }
        case .silent:
            applyCurveSpeed(points: ThermalCurve.silentPoints)
        case .boost:
            runFans(atFraction: 1)
        case .custom:
            applyCurveSpeed(points: customCurve)
        }
    }

    /// Sets every fan that is not held by hand to the curve's speed for the current temperature.
    private func applyCurveSpeed(points: [CurvePoint], useHysteresis: Bool = false) {
        guard hasTemperatures else { return }
        let controlTemp = curveControlTemperature
        if useHysteresis, let previousTemp = lastCurveEvalTemp, abs(controlTemp - previousTemp) < 2.0 {
            return
        }
        lastCurveEvalTemp = controlTemp
        let fraction = ThermalCurve.evaluate(temperature: controlTemp, points: points)
        lastCurveWriteTime = Date()
        for idx in fans.indices where heldTargets[fans[idx].id] == nil {
            let target = fans[idx].rpm(forFraction: fraction)
            fans[idx].targetRPM = target
            fans[idx].isManual = true
            if case .liveSMC = hardwareStatus {
                let previous = lastWrittenTargets[fans[idx].id] ?? 0
                if !useHysteresis || abs(previous - target) >= 120 {
                    writeHardwareTarget(fanID: fans[idx].id, rpm: target)
                }
            }
        }
    }

    private func writeHardwareTarget(fanID: Int, rpm: Double) {
        lastWrittenTargets[fanID] = rpm
        write(.speed(rpm, askedAt: isUserAction ? Date() : nil), fanID: fanID)
    }

    private func writeHardwareAuto(fanID: Int) {
        lastWrittenTargets.removeValue(forKey: fanID)
        write(.auto, fanID: fanID)
    }

    /// Sends a change to the serial write queue. Only the newest one for each fan is carried out: dragging a curve
    /// point asks for far more changes than the helper can make.
    private func write(_ change: PendingWrites.Change, fanID: Int) {
        let issued = Date()
        guard pending.add(change, fanID: fanID) else { return }
        let writer = self.writer, pending = self.pending, refusals = self.refusals
        writeQueue.async { [weak self] in
            guard let change = pending.begin(fanID: fanID) else { return }
            defer { pending.end(fanID: fanID) }
            do {
                switch change {
                case .auto:
                    try writer.setAuto(fanIndex: fanID)
                case .speed(let rpm, let askedAt):
                    // One refusal covers everything asked for up to that moment, so Cancel is only needed once.
                    let mayAsk = askedAt.map { $0 > refusals.latest } ?? false
                    do {
                        try writer.setManualRPM(fanIndex: fanID, rpm: rpm, mayAsk: mayAsk)
                    } catch PrivilegedWriter.WriteError.authorizationCancelled {
                        refusals.record()
                        throw PrivilegedWriter.WriteError.authorizationCancelled
                    }
                }
                let installed = writer.isPasswordlessInstalled
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if installed && !self.isPasswordlessEnabled { self.refreshAccess() }
                    if let old = self.lastWriteError {
                        if self.lastErrorMessage == old { self.lastErrorMessage = nil }
                        self.lastWriteError = nil
                    }
                }
            } catch {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.refreshAccess()
                    self.handleWriteError(error, change: change, issued: change.askedAt ?? issued)
                }
            }
        }
    }

    private func handleWriteError(_ error: any Error, change: PendingWrites.Change, issued: Date) {
        if case .speed = change {
            switch error {
            case PrivilegedWriter.WriteError.authorizationCancelled, PrivilegedWriter.WriteError.accessNeeded:
                // Ignore if the user has asked for something newer, or this was already dealt with.
                let decided = max(issued, refusals.latest)
                let isControlling = mode != .auto || hasTemporaryControl
                guard lastUserAction <= decided, isControlling else { return }
                stopControlling(message: error.localizedDescription)
                return
            default:
                break
            }
        }
        if case PrivilegedWriter.WriteError.accessNeeded = error {
            lastErrorMessage = "Vane couldn’t hand the fan back to macOS. Allow fan access in Settings, or restart your Mac."
        } else {
            lastErrorMessage = error.localizedDescription
        }
        lastWriteError = lastErrorMessage
    }

    private func save(_ value: some Encodable, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }
}

/// The newest change waiting for each fan.
private final class PendingWrites: @unchecked Sendable {
    enum Change: Sendable {
        case auto
        /// `askedAt` is set when the user asked for this. Only then may it lead to a password prompt.
        case speed(Double, askedAt: Date?)

        var askedAt: Date? {
            if case .speed(_, let date) = self { return date }
            return nil
        }
    }

    private let lock = NSLock()
    private var waiting: [Int: Change] = [:]
    private var running: Set<Int> = []

    /// Fans with a change waiting or being made.
    var fans: Set<Int> {
        lock.lock()
        defer { lock.unlock() }
        return running.union(waiting.keys)
    }

    /// True if this needs a new place in the queue; false if it replaced a change that already had one.
    func add(_ change: Change, fanID: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let old = waiting[fanID]
        if case .speed(let rpm, nil) = change, let asked = old?.askedAt {
            // Still the outcome of something the user did, so it may still ask.
            waiting[fanID] = .speed(rpm, askedAt: asked)
        } else {
            waiting[fanID] = change
        }
        return old == nil
    }

    func begin(fanID: Int) -> Change? {
        lock.lock()
        defer { lock.unlock() }
        guard let change = waiting.removeValue(forKey: fanID) else { return nil }
        running.insert(fanID)
        return change
    }

    func end(fanID: Int) {
        lock.lock()
        running.remove(fanID)
        lock.unlock()
    }
}

/// When the user last refused a password prompt.
private final class Refusals: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date = .distantPast

    var latest: Date {
        lock.lock()
        defer { lock.unlock() }
        return date
    }

    func record() {
        lock.lock()
        date = Date()
        lock.unlock()
    }
}
