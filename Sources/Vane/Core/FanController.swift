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
            UserDefaults.standard.set(mode.rawValue, forKey: Keys.mode)
            onMenuBarNeedsUpdate?()
            guard !isSettingModeSilently else { return }
            heldTargets.removeAll()
            lastCurveEvalTemp = nil
            applyCurrentMode()
        }
    }

    public var customCurve: [CurvePoint] {
        didSet {
            persistCurve()
            if cooldownSecondsRemaining > 0 {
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
            if mode == .custom && !manualOverrideActive && cooldownSecondsRemaining == 0 {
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
            if autoOnBattery && batteryPower() == true && mode != .auto && cooldownSecondsRemaining == 0 {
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

    /// Instant UI sync callbacks wired by the app delegate (avoids polling delay).
    public var onMenuBarNeedsUpdate: (() -> Void)?
    public var onDockIconVisibilityChanged: ((Bool) -> Void)?

    public private(set) var cooldownSecondsRemaining: Int = 0 {
        didSet { onMenuBarNeedsUpdate?() }
    }
    public private(set) var safetyTriggeredMessage: String?
    public private(set) var launchAtLoginEnabled: Bool = false

    public var primaryTemperature: Double {
        sensors.map(\.celsius).max() ?? 42
    }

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
        guard let fan = fans.first else { return mode.summary }
        if mode == .auto {
            return fan.currentRPM < 200 ? "macOS will start \(fans.count > 1 ? "them" : "it") when needed" : "macOS is controlling the \(noun)"
        }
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
        if isWindowVisible || cooldownSecondsRemaining > 0 { return .active }
        if isPopoverOpen { return .popover }
        return .background
    }

    private enum Keys {
        static let mode = "vane.mode"
        static let curve = "vane.customCurve"
        static let restoreAutoOnQuit = "vane.restoreAutoOnQuit"
        static let showMenuBarMetrics = "vane.showMenuBarMetrics"
        static let temperatureUnit = "vane.temperatureUnit"
        static let menuBarStyle = "vane.menuBarStyle"
        static let curveSensorSource = "vane.curveSensorSource"
        static let autoSafetyOverride = "vane.autoSafetyOverride"
        static let autoOnBattery = "vane.autoOnBattery"
        static let hideDockIcon = "vane.hideDockIcon"
    }

    private let smc = SMCClient()
    private let writer = PrivilegedWriter()
    private let writeQueue = DispatchQueue(label: "com.vane.smc.write", qos: .userInitiated)
    private var ringBuffer = RingBuffer<TelemetrySample>(capacity: 60)
    private var timer: DispatchSourceTimer?
    private var cooldownTimer: DispatchSourceTimer?
    private var previousModeBeforeCooldown: FanMode = .auto
    private var simTick: Double = 0
    /// VANE_PREVIEW_HEAT adds degrees to simulated readings, for checking hot states.
    private let previewHeat = Double(ProcessInfo.processInfo.environment["VANE_PREVIEW_HEAT"] ?? "") ?? 0
    private var lastCurveWriteTime: Date = .distantPast
    private var lastCurveEvalTemp: Double?
    private var lastWrittenTargets: [Int: Double] = [:]
    private var isSettingModeSilently: Bool = false
    private var heldTargets: [Int: Double] = [:]
    private var manualOverrideActive: Bool { !heldTargets.isEmpty }
    private var cooldownGeneration = 0
    private var batteryOverride = false
    private let batteryPower: () -> Bool?

    public convenience init() {
        self.init(batteryPower: Self.isOnBatteryPower)
    }

    init(batteryPower: @escaping () -> Bool?, simulate: Bool = false) {
        self.batteryPower = batteryPower
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: Keys.mode), let saved = FanMode(rawValue: raw) {
            self.mode = saved
        } else {
            self.mode = .auto
        }

        if let data = defaults.data(forKey: Keys.curve),
           let decoded = try? JSONDecoder().decode([CurvePoint].self, from: data),
           decoded.count >= 2 {
            self.customCurve = decoded
        } else {
            self.customCurve = ThermalCurve.defaultPoints
        }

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
        if simulate {
            loadSimulatedHardware()
            return
        }
        bootstrapHardware()
        // Silent and Custom re-apply on the next sample; Boost needs an explicit push.
        if mode == .boost { applyCurrentMode() }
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
        if cooldownSecondsRemaining > 0 {
            cancelCooldown(restorePrevious: false)
        }
        heldTargets.removeAll()
        lastCurveEvalTemp = nil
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
        previousModeBeforeCooldown = mode
        guard seconds > 0 else { return }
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
            if previousModeBeforeCooldown == .auto {
                resetToAuto()
            } else if manualOverrideActive {
                restoreHeldTargets()
            } else {
                // The mode itself never changed, so re-apply its speed explicitly.
                lastCurveEvalTemp = nil
                applyCurrentMode()
            }
        }
        rescheduleTimer()
    }

    public func enablePasswordlessControl() {
        lastErrorMessage = nil
        do {
            try writer.installPasswordlessHelper()
            isPasswordlessEnabled = writer.isPasswordlessInstalled
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func disablePasswordlessControl() {
        lastErrorMessage = nil
        do {
            try writer.uninstallPasswordlessHelper()
            isPasswordlessEnabled = writer.isPasswordlessInstalled
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func setWindowVisible(_ visible: Bool) {
        guard isWindowVisible != visible else { return }
        isWindowVisible = visible
        rescheduleTimer()
        if visible {
            isPasswordlessEnabled = writer.isPasswordlessInstalled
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

    private func restoreHeldTargets() {
        for idx in fans.indices {
            let id = fans[idx].id
            if let rpm = heldTargets[id] {
                applyHeldTarget(rpm, at: idx)
            } else if fans[idx].isManual {
                fans[idx].isManual = false
                if case .liveSMC = hardwareStatus { writeHardwareAuto(fanID: id) }
            }
        }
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
        lastErrorMessage = nil
        if cooldownSecondsRemaining > 0 {
            cancelCooldown(restorePrevious: false)
        }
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
            if cooldownSecondsRemaining > 0 { cancelCooldown(restorePrevious: false) }
            batteryOverride = autoOnBattery && batteryPower() == true
        }
        for idx in fans.indices {
            let target = fans[idx].rpm(forFraction: fraction)
            if switchToCustom {
                applyHeldTarget(target, at: idx)
                continue
            }
            fans[idx].targetRPM = target
            fans[idx].isManual = true
            if case .liveSMC = hardwareStatus {
                writeHardwareTarget(fanID: fans[idx].id, rpm: target)
            }
        }
        if switchToCustom && (mode == .auto || mode == .silent || mode == .boost) {
            isSettingModeSilently = true
            mode = .custom
            isSettingModeSilently = false
        }
    }

    public func resetToAuto() {
        if cooldownSecondsRemaining > 0 { cancelCooldown(restorePrevious: false) }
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
        writeQueue.sync {} // Let any pending speed change land first, so it cannot undo the hand-back.
        // A cool-down started from Auto also holds the fan, so check for that as well as the mode.
        let isControlling = mode != .auto || cooldownSecondsRemaining > 0
        if restoreAutoOnQuit, isControlling, case .liveSMC = hardwareStatus {
            for fan in fans {
                try? writer.setAuto(fanIndex: fan.id)
            }
        }
        smc.close()
    }

    // MARK: - Private

    private func bootstrapHardware() {
        // VANE_PREVIEW=1 or 2 runs with that many simulated fans and never touches hardware.
        if let raw = ProcessInfo.processInfo.environment["VANE_PREVIEW"], let count = Int(raw), count > 0 {
            hardwareStatus = .simulated(reason: "Preview requested")
            loadSimulatedHardware()
            if count == 1 { fans.removeLast() }
            recordSample()
            return
        }
        do {
            try smc.open()
            let detectedFans = smc.readFans()
            if !detectedFans.isEmpty {
                hardwareStatus = .liveSMC
                fans = detectedFans
                let detectedSensors = smc.readThermalSensors()
                sensors = detectedSensors.isEmpty ? defaultSimulatedSensors() : detectedSensors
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

    private func sample(restoringAfterWake: Bool = false) {
        if case .liveSMC = hardwareStatus {
            let liveFans = smc.readFans()
            if !liveFans.isEmpty {
                fans = liveFans
            }
            let liveSensors = smc.readThermalSensors()
            if !liveSensors.isEmpty {
                sensors = liveSensors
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

        // Optional battery saver: hand back to Auto automatically when unplugged.
        if autoOnBattery, let onBattery = batteryPower() {
            if !onBattery { batteryOverride = false }
            if onBattery && !batteryOverride && mode != .auto && cooldownSecondsRemaining == 0 {
                resetToAuto()
            }
        }

        // Safety override: if peak temp hits 92°C during low manual/silent control, restore Auto.
        if autoSafetyOverride && primaryTemperature >= 92 && mode != .auto && mode != .boost && cooldownSecondsRemaining == 0 {
            safetyTriggeredMessage = "Reached \(temperatureUnit.format(primaryTemperature, decimals: 0)), so Vane handed the fan back to macOS."
            resetToAuto()
        } else if primaryTemperature < 82 {
            safetyTriggeredMessage = nil
        }

        if restoringAfterWake {
            if cooldownSecondsRemaining > 0 {
                setAllFans(fraction: 1, switchToCustom: false)
            } else if manualOverrideActive {
                restoreHeldTargets()
            } else if mode != .auto {
                applyCurrentMode()
            }
        } else if mode == .custom && !manualOverrideActive && cooldownSecondsRemaining == 0 && Date().timeIntervalSince(lastCurveWriteTime) > 6.0 {
            applyCurveSpeed(points: customCurve, useHysteresis: true)
        } else if mode == .silent && !manualOverrideActive && cooldownSecondsRemaining == 0 && Date().timeIntervalSince(lastCurveWriteTime) > 6.0 {
            applyCurveSpeed(points: ThermalCurve.silentPoints, useHysteresis: true)
        }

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
            setAllFans(fraction: 1.0, switchToCustom: false)
        case .custom:
            applyCurveSpeed(points: customCurve)
        }
    }

    private func applyCurveSpeed(points: [CurvePoint], useHysteresis: Bool = false) {
        let controlTemp = curveControlTemperature
        if useHysteresis, let previousTemp = lastCurveEvalTemp, abs(controlTemp - previousTemp) < 2.0 {
            return
        }
        lastCurveEvalTemp = controlTemp
        let fraction = ThermalCurve.evaluate(temperature: controlTemp, points: points)
        lastCurveWriteTime = Date()
        for idx in fans.indices {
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
        let writer = self.writer
        lastWrittenTargets[fanID] = rpm
        writeQueue.async { [weak self] in
            do {
                try writer.setManualRPM(fanIndex: fanID, rpm: rpm)
                let installed = writer.isPasswordlessInstalled
                Task { @MainActor [weak self] in
                    self?.isPasswordlessEnabled = installed
                }
            } catch {
                let message = error.localizedDescription
                Task { @MainActor [weak self] in
                    self?.lastErrorMessage = message
                }
            }
        }
    }

    private func writeHardwareAuto(fanID: Int) {
        let writer = self.writer
        lastWrittenTargets.removeValue(forKey: fanID)
        writeQueue.async { [weak self] in
            do {
                try writer.setAuto(fanIndex: fanID)
                let installed = writer.isPasswordlessInstalled
                Task { @MainActor [weak self] in
                    self?.isPasswordlessEnabled = installed
                }
            } catch {
                let message = error.localizedDescription
                Task { @MainActor [weak self] in
                    self?.lastErrorMessage = message
                }
            }
        }
    }

    private func persistCurve() {
        if let data = try? JSONEncoder().encode(customCurve) {
            UserDefaults.standard.set(data, forKey: Keys.curve)
        }
    }
}
