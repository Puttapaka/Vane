// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import XCTest
@testable import VaneCore

/// Pretend fans and sensors. Speeds jump straight to whatever was last written.
private final class FakeMac: FanHardware, FanWriting, @unchecked Sendable {
    private let lock = NSLock()
    private var targets: [Int: Double] = [:]
    private var _installed: Bool
    private var _prompts = 0
    private var _calls: [String] = []
    var temperature: Double? = 50
    /// What the user does at a password prompt.
    var allows = true
    var promptDelay: TimeInterval = 0
    /// How long the helper takes to change a speed.
    var writeDelay: TimeInterval = 0
    var writesFail = false
    /// The fan never gets past this.
    var limit = Double.infinity
    private var _writes = 0
    let fanCount: Int

    init(fans: Int = 2, installed: Bool = true) {
        fanCount = fans
        _installed = installed
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    var writes: Int { locked { _writes } }
    /// Puts a fan where something other than this controller would have left it. Nil: macOS runs it.
    func force(_ id: Int, _ rpm: Double?) { locked { targets[id] = rpm } }
    var prompts: Int { locked { _prompts } }
    var calls: [String] { locked { _calls } }

    func open() throws {}
    func close() {}
    func readFans() -> [FanState] {
        (0..<fanCount).map { id in
            let target = locked { targets[id] }
            return FanState(id: id, label: "Fan \(id)", currentRPM: min(limit, target ?? 0), targetRPM: target ?? 1000, minRPM: 1000, maxRPM: 5000, isManual: target != nil)
        }
    }
    func readThermalSensors() -> [ThermalSensor] {
        temperature.map { [ThermalSensor(id: "cpu", label: "CPU", celsius: $0)] } ?? []
    }

    var isPasswordlessInstalled: Bool { locked { _installed } }
    var isHelperOutdated: Bool { false }

    private func ask() throws {
        locked { _prompts += 1 }
        Thread.sleep(forTimeInterval: promptDelay)
        guard allows else { throw PrivilegedWriter.WriteError.authorizationCancelled }
    }
    func setManualRPM(fanIndex: Int, rpm: Double, mayAsk: Bool) throws {
        if !isPasswordlessInstalled {
            guard mayAsk else { throw PrivilegedWriter.WriteError.accessNeeded }
            try ask()
            locked { _installed = true }
        }
        Thread.sleep(forTimeInterval: writeDelay)
        if writesFail { throw PrivilegedWriter.WriteError.executionFailed("Failed to write") }
        locked { targets[fanIndex] = rpm; _writes += 1 }
    }
    func setAuto(fanIndex: Int) throws {
        guard isPasswordlessInstalled else { return }
        Thread.sleep(forTimeInterval: writeDelay)
        locked { targets[fanIndex] = nil }
    }
    func installPasswordlessHelper() throws {
        try ask()
        locked { _installed = true }
    }
    func uninstallPasswordlessHelper(handingBack fanIndexes: [Int]) throws {
        try ask()
        locked {
            for id in fanIndexes { targets[id] = nil }
            _calls.append("uninstall")
            _installed = false
        }
    }
    func stopAsking() {}
    func target(_ id: Int) -> Double? { locked { targets[id] } }
}

@MainActor
final class FanControlTests: XCTestCase {
    private let keys = ["vane.mode", "vane.customCurve", "vane.autoSafetyOverride", "vane.autoOnBattery", "vane.curveSensorSource", "vane.curves", "vane.activeCurve", "vane.appRules", "vane.quietHours", "vane.fanCheck"]

    override func setUp() async throws { clear() }
    override func tearDown() async throws { clear() }
    private func clear() { keys.forEach(UserDefaults.standard.removeObject(forKey:)) }

    private func make(_ mac: FakeMac) -> FanController {
        let controller = FanController(batteryPower: { false }, hardware: mac, writer: mac)
        controller.curveInterval = 0
        return controller
    }

    // MARK: - Temperatures

    func testNoSensorsIsNeverReplacedByAMadeUpTemperature() async {
        let mac = FakeMac()
        mac.temperature = nil
        let controller = make(mac)
        XCTAssertFalse(controller.hasTemperatures)
        XCTAssertEqual(controller.temperatureText, "–")
        XCTAssertTrue(controller.history.isEmpty)
        controller.select(.silent)
        controller.select(.custom)
        XCTAssertEqual(controller.mode, .auto)
        controller.select(.boost)
        XCTAssertEqual(controller.mode, .boost)
    }

    func testLosingSensorsHandsTheFanBack() async {
        for held in [false, true] {
            let mac = FakeMac()
            let controller = make(mac)
            controller.select(.custom)
            if held { controller.setTargetRPM(1500, forFan: nil) }
            await controller.finishWrites()
            XCTAssertNotNil(mac.target(0))
            mac.temperature = nil
            controller.sample()
            controller.sample()
            XCTAssertEqual(controller.mode, .custom, "A brief glitch should not change anything")
            controller.sample()
            await controller.finishWrites()
            XCTAssertEqual(controller.mode, .auto)
            XCTAssertNil(mac.target(0))
        }
    }

    func testASavedCurveModeNeedsSensorsAtLaunch() async {
        UserDefaults.standard.set("silent", forKey: "vane.mode")
        let mac = FakeMac()
        mac.temperature = nil
        let controller = make(mac)
        controller.sample()
        XCTAssertEqual(controller.mode, .auto)
    }

    // MARK: - Two fans

    func testHoldingOneFanLeavesTheOtherOnTheCurve() async {
        let mac = FakeMac()
        let controller = make(mac)
        controller.select(.custom)
        controller.setTargetRPM(1500, forFan: 0)
        await controller.finishWrites()
        let cool = mac.target(1)!
        mac.temperature = 80
        controller.sample()
        await controller.finishWrites()
        XCTAssertEqual(mac.target(0), 1500)
        XCTAssertGreaterThan(mac.target(1)!, cool + 500)

        controller.triggerCooldown()
        controller.cancelCooldown(restorePrevious: true)
        await controller.finishWrites()
        XCTAssertEqual(mac.target(0), 1500)
        XCTAssertLessThan(mac.target(1)!, 5000)
    }

    func testHoldingOneFanFromAutoLeavesTheOtherWithMacOS() async {
        let mac = FakeMac()
        let controller = make(mac)
        controller.setTargetRPM(1500, forFan: 0)
        mac.temperature = 80
        controller.sample()
        await controller.finishWrites()
        XCTAssertEqual(mac.target(0), 1500)
        XCTAssertNil(mac.target(1))
    }

    // MARK: - Password prompts

    func testCancellingThePasswordAsksOnceAndReturnsToAuto() async {
        let mac = FakeMac(installed: false)
        mac.allows = false
        let controller = make(mac)
        controller.select(.custom)
        await controller.finishWrites()
        XCTAssertEqual(mac.prompts, 1, "Two fans must not mean two prompts")
        XCTAssertEqual(controller.mode, .auto)
        XCTAssertNotNil(controller.lastErrorMessage)

        mac.temperature = 85
        controller.sample()
        controller.select(.auto)
        controller.handleSystemWake()
        await controller.finishWrites()
        controller.handleQuit()
        XCTAssertEqual(mac.prompts, 1, "Only a new choice may ask again")
    }

    func testChoosingAgainAsksAgainAndWorks() async {
        let mac = FakeMac(installed: false)
        mac.allows = false
        let controller = make(mac)
        controller.select(.boost)
        await controller.finishWrites()
        mac.allows = true
        controller.select(.boost)
        await controller.finishWrites()
        XCTAssertEqual(mac.prompts, 2)
        XCTAssertEqual(controller.mode, .boost)
        XCTAssertEqual(mac.target(1), 5000)
    }

    func testLaunchingWithASavedModeDoesNotAsk() async {
        UserDefaults.standard.set("boost", forKey: "vane.mode")
        let mac = FakeMac(installed: false)
        let controller = make(mac)
        await controller.finishWrites()
        XCTAssertEqual(mac.prompts, 0)
        XCTAssertEqual(controller.mode, .auto)
    }

    // MARK: - Fan access

    func testRemovingAccessHandsTheFanBackWithoutBlocking() async throws {
        let mac = FakeMac()
        mac.promptDelay = 0.3
        let controller = make(mac)
        controller.select(.boost)
        await controller.finishWrites()

        let start = Date()
        controller.disablePasswordlessControl()
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.1, "The app must stay responsive while the prompt is open")
        XCTAssertTrue(controller.isChangingAccess)
        await controller.finishWrites()

        XCTAssertFalse(controller.isChangingAccess)
        XCTAssertNil(mac.target(0))
        XCTAssertEqual(controller.mode, .auto)
        XCTAssertFalse(controller.isPasswordlessEnabled)
    }

    func testCancellingRemovalChangesNothing() async {
        let mac = FakeMac()
        let controller = make(mac)
        controller.select(.boost)
        await controller.finishWrites()
        mac.allows = false
        controller.disablePasswordlessControl()
        await controller.finishWrites()
        XCTAssertEqual(controller.mode, .boost)
        XCTAssertEqual(mac.target(0), 5000)
        XCTAssertNil(controller.lastErrorMessage)
    }

    func testRemovalScriptHandsBackBeforeDeleting() throws {
        let script = PrivilegedWriter.uninstallScript(handingBack: [0, 1])
        let handBack = try XCTUnwrap(script.range(of: "vane-smc-helper' auto 1"))
        let delete = try XCTUnwrap(script.range(of: "rm -f"))
        XCTAssertLessThan(handBack.lowerBound, delete.lowerBound)
    }

    // MARK: - Staying in step with the fan

    func testDraggingTheCurveDoesNotPileUpFanChanges() async {
        let mac = FakeMac(fans: 1)
        mac.writeDelay = 0.02
        let controller = make(mac)
        controller.select(.custom)
        await controller.finishWrites()
        for step in 0..<150 { controller.updateCurvePoint(id: 0, temperature: 40, fanFraction: Double(step) / 1000) }
        let start = Date()
        controller.handleQuit()
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5, "Quitting must not wait for every step of a drag")
        XCTAssertNil(mac.target(0))
        XCTAssertLessThan(mac.writes, 10)
    }

    func testAFanLeftHeldIsHandedBackAtLaunch() async {
        // As after a crash during a cool down that started from Auto.
        let mac = FakeMac(fans: 1)
        mac.force(0, 5000)
        let controller = make(mac)
        await controller.finishWrites()
        XCTAssertEqual(controller.mode, .auto)
        XCTAssertNil(mac.target(0))
    }

    func testControlIsTakenBackIfMacOSDropsIt() async {
        for hold in [false, true] {
            let mac = FakeMac(fans: 1)
            let controller = make(mac)
            if hold { controller.setTargetRPM(2500, forFan: nil) } else { controller.select(.boost) }
            await controller.finishWrites()
            mac.force(0, nil)
            for _ in 0..<3 {
                controller.sample()
                await controller.finishWrites()
            }
            XCTAssertEqual(mac.target(0), hold ? 2500 : 5000)
        }
    }

    func testAFailedChangeIsTriedAgainAndTheErrorClears() async {
        let mac = FakeMac(fans: 1)
        let controller = make(mac)
        mac.writesFail = true
        controller.select(.boost)
        await controller.finishWrites()
        XCTAssertNotNil(controller.lastErrorMessage)
        mac.writesFail = false
        for _ in 0..<3 {
            controller.sample()
            await controller.finishWrites()
        }
        XCTAssertEqual(mac.target(0), 5000)
        XCTAssertNil(controller.lastErrorMessage)
    }

    func testHeatMessageGoesAwayWhenAnotherModeIsChosen() async {
        let mac = FakeMac(fans: 1)
        let controller = make(mac)
        controller.select(.silent)
        mac.temperature = 95
        controller.sample()
        XCTAssertNotNil(controller.safetyTriggeredMessage)
        XCTAssertEqual(controller.mode, .auto)
        controller.select(.boost)
        XCTAssertNil(controller.safetyTriggeredMessage, "Vane is running the fan again")
    }

    /// Hundreds of random actions. Whatever happens, the fan must be doing what the app says it is.
    func testRandomUseNeverLeavesTheFanOutOfStep() async {
        var random = SystemRandomNumberGenerator()
        for round in 0..<40 {
            clear()
            let mac = FakeMac(fans: round % 2 + 1)
            let controller = make(mac)
            controller.appRules = [resolve]
            var log: [String] = []
            for _ in 0..<40 {
                let action = Int.random(in: 0..<14, using: &random)
                log.append("\(action)")
                switch action {
                case 0: controller.select(.auto)
                case 1: controller.select(.silent)
                case 2: controller.select(.boost)
                case 3: controller.select(.custom)
                case 4: controller.setTargetRPM(.random(in: 0...9000, using: &random), forFan: [nil, 0, 1].randomElement(using: &random)!)
                case 5: controller.triggerCooldown()
                case 6: controller.updateCurvePoint(id: .random(in: 0..<4, using: &random), temperature: .random(in: 0...130, using: &random), fanFraction: .random(in: -1...2, using: &random))
                case 7: controller.handleSystemWake()
                case 9: controller.setRunningApps(Bool.random(using: &random) ? ["resolve"] : [])
                case 10: controller.quietHours = QuietHours(isOn: .random(using: &random), start: 0, end: 1440)
                case 11: controller.startFanCheck()
                case 12: controller.stopFanCheck()
                case 8: mac.temperature = .random(in: 35...99, using: &random)
                default: controller.sample()
                }
                await controller.finishWrites()
                let state = "round \(round): \(log.joined(separator: " "))"
                for id in 0..<mac.fanCount {
                    if let check = controller.fanCheck {
                        XCTAssertEqual(mac.target(id), 1000 + 4000 * check.fraction, state)
                    } else if controller.cooldownSecondsRemaining > 0 || controller.mode == .boost {
                        XCTAssertEqual(mac.target(id), 5000, state)
                    } else if controller.mode == .auto {
                        XCTAssertNil(mac.target(id), state)
                    } else if let target = mac.target(id) {
                        XCTAssertTrue((1000...5000).contains(target), state)
                    }
                }
                let curve = controller.customCurve
                XCTAssertTrue(zip(curve, curve.dropFirst()).allSatisfy { $0.temperature < $1.temperature && $0.fanFraction <= $1.fanFraction }, state)
            }
            controller.handleQuit()
            for id in 0..<mac.fanCount { XCTAssertNil(mac.target(id)) }
        }
    }

    func testBrokenReadingsAreIgnored() {
        func decode(_ value: Float) -> Double? {
            SMCClient.decode(typeCode: SMCClient.fourCharCode("flt "), bytes: withUnsafeBytes(of: value) { Array($0) })
        }
        XCTAssertEqual(decode(42), 42)
        XCTAssertNil(decode(.nan))
        XCTAssertNil(decode(.infinity))
    }

    // MARK: - App rules and quiet hours

    private let resolve = AppRule(id: "resolve", name: "Resolve", path: "", mode: .boost)
    private let music = AppRule(id: "music", name: "Music", path: "", mode: .silent)

    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: hour, minute: minute))!
    }

    func testARuleRunsWhileItsAppIsOpenAndThenGoesBack() async {
        let mac = FakeMac(fans: 1)
        let controller = make(mac)
        controller.appRules = [resolve, music]
        controller.select(.silent)
        controller.setRunningApps(["resolve", "music"])
        await controller.finishWrites()
        XCTAssertEqual(controller.mode, .boost, "The first rule in the list wins")
        XCTAssertEqual(mac.target(0), 5000)
        XCTAssertEqual(controller.activeAutomation, .app(resolve))
        XCTAssertEqual(UserDefaults.standard.string(forKey: "vane.mode"), "silent", "The next launch must start from the user's choice")
        controller.setRunningApps([])
        XCTAssertEqual(controller.mode, .silent)
        XCTAssertNil(controller.activeAutomation)
    }

    func testARuleGivesBackAHeldSpeed() async {
        let mac = FakeMac()
        let controller = make(mac)
        controller.appRules = [resolve]
        controller.setTargetRPM(2200, forFan: 0)
        controller.setRunningApps(["resolve"])
        await controller.finishWrites()
        XCTAssertEqual(mac.target(1), 5000)
        controller.setRunningApps([])
        await controller.finishWrites()
        XCTAssertEqual(mac.target(0), 2200)
        XCTAssertNil(mac.target(1), "macOS was running this one")
        XCTAssertTrue(controller.isHoldingSpeed)
    }

    func testTheUserOverrulesARule() async {
        let controller = make(FakeMac())
        controller.appRules = [resolve]
        controller.setRunningApps(["resolve"])
        controller.select(.silent)
        controller.sample()
        XCTAssertEqual(controller.mode, .silent)
        XCTAssertNil(controller.activeAutomation)
        controller.setRunningApps([])
        XCTAssertEqual(controller.mode, .silent, "Closing the app must not undo the user's choice")
        controller.setRunningApps(["resolve"])
        XCTAssertEqual(controller.mode, .boost, "It works again next time")
    }

    func testQuietHoursStartAndEnd() async {
        let controller = make(FakeMac())
        var now = at(21, 59)
        controller.clock = { now }
        controller.select(.custom)
        controller.quietHours = QuietHours(isOn: true)
        XCTAssertEqual(controller.mode, .custom)
        now = at(22)
        controller.sample()
        XCTAssertEqual(controller.mode, .silent)
        controller.appRules = [resolve]
        controller.setRunningApps(["resolve"])
        XCTAssertEqual(controller.mode, .boost, "An open app comes before quiet hours")
        controller.setRunningApps([])
        XCTAssertEqual(controller.mode, .silent)
        now = at(7)
        controller.sample()
        XCTAssertEqual(controller.mode, .custom)
    }

    func testQuietHoursPastMidnight() {
        let night = QuietHours(isOn: true)
        XCTAssertTrue(night.contains(minute: 23 * 60) && night.contains(minute: 0) && night.contains(minute: 6 * 60 + 59))
        XCTAssertFalse(night.contains(minute: 7 * 60) || night.contains(minute: 12 * 60))
        let day = QuietHours(isOn: true, start: 9 * 60, end: 17 * 60)
        XCTAssertTrue(day.contains(minute: 9 * 60))
        XCTAssertFalse(day.contains(minute: 17 * 60) || day.contains(minute: 2))
        XCTAssertFalse(QuietHours(isOn: true, start: 60, end: 60).contains(minute: 60))
    }

    func testHeatStillWinsDuringQuietHours() async {
        let mac = FakeMac(fans: 1)
        let controller = make(mac)
        var alerts = 0
        controller.onHeatHandback = { _ in alerts += 1 }
        controller.clock = { self.at(23) }
        controller.quietHours = QuietHours(isOn: true)
        XCTAssertEqual(controller.mode, .silent)
        mac.temperature = 95
        for _ in 0..<5 { controller.sample() }
        await controller.finishWrites()
        XCTAssertEqual(controller.mode, .auto)
        XCTAssertNil(mac.target(0))
        XCTAssertEqual(alerts, 1, "One alert, not one for every reading")
    }

    func testRulesNeverAskForAPasswordOrFightTheBatterySetting() async {
        let locked = FakeMac(installed: false)
        let controller = make(locked)
        controller.appRules = [resolve]
        controller.setRunningApps(["resolve"])
        controller.sample()
        await controller.finishWrites()
        XCTAssertEqual(locked.prompts, 0)
        XCTAssertEqual(controller.mode, .auto)

        var onBattery = false
        let mac = FakeMac()
        let portable = FanController(batteryPower: { onBattery }, hardware: mac, writer: mac)
        portable.autoOnBattery = true
        portable.setRunningApps(["resolve"])
        XCTAssertEqual(portable.mode, .boost)
        onBattery = true
        portable.sample()
        XCTAssertEqual(portable.mode, .auto)
        onBattery = false
        portable.sample()
        XCTAssertEqual(portable.mode, .boost)
    }

    func testACoolDownFinishesBeforeARuleApplies() async {
        let mac = FakeMac(fans: 1)
        let controller = make(mac)
        controller.appRules = [music]
        controller.triggerCooldown()
        controller.setRunningApps(["music"])
        await controller.finishWrites()
        XCTAssertEqual(mac.target(0), 5000)
        controller.cancelCooldown(restorePrevious: true)
        controller.sample()
        XCTAssertEqual(controller.mode, .silent)
    }

    // MARK: - Fan check

    private func runCheck(_ mac: FakeMac, _ controller: FanController) async {
        var now = at(12)
        controller.clock = { now }
        controller.startFanCheck()
        for _ in 0..<60 where controller.fanCheck != nil {
            await controller.finishWrites()
            now += 1.5
            controller.sample()
        }
        await controller.finishWrites()
        XCTAssertNil(controller.fanCheck)
    }

    func testFanCheckTellsAGoodFanFromABadOne() async throws {
        let mac = FakeMac()
        let controller = make(mac)
        controller.setTargetRPM(2200, forFan: nil)
        await runCheck(mac, controller)
        let good = try XCTUnwrap(controller.lastFanCheck)
        XCTAssertTrue(good.isGood)
        XCTAssertEqual(good.readings.count, 6)
        XCTAssertEqual(mac.target(0), 2200, "It goes back to what it was doing")

        mac.limit = 3000
        await runCheck(mac, controller)
        XCTAssertFalse(controller.lastFanCheck!.isGood)
        mac.limit = 0
        controller.select(.auto)
        await runCheck(mac, controller)
        XCTAssertTrue(controller.lastFanCheck!.summary.contains("didn’t spin"))
        XCTAssertNil(mac.target(0))
    }

    func testFanCheckStopsForHeatAndForTheUser() async {
        let mac = FakeMac(fans: 1)
        let controller = make(mac)
        controller.startFanCheck()
        await controller.finishWrites()
        mac.temperature = 95
        controller.sample()
        await controller.finishWrites()
        XCTAssertNil(controller.fanCheck)
        XCTAssertNil(mac.target(0))
        XCTAssertNil(controller.lastFanCheck)
        mac.temperature = 50
        controller.startFanCheck()
        controller.select(.boost)
        await controller.finishWrites()
        XCTAssertNil(controller.fanCheck)
        XCTAssertEqual(mac.target(0), 5000)
    }

    // MARK: - Saved curves

    func testCurvesAreKeptApartAndSurviveARestart() async {
        let old = [CurvePoint(id: 0, temperature: 40, fanFraction: 0.2), CurvePoint(id: 1, temperature: 90, fanFraction: 0.9)]
        UserDefaults.standard.set(try! JSONEncoder().encode(old), forKey: "vane.customCurve")
        let controller = make(FakeMac())
        XCTAssertEqual(controller.customCurve, old, "A curve from an earlier version is kept")
        let first = controller.activeCurveID
        controller.addCurve()
        controller.renameCurve(controller.activeCurveID, to: "Night")
        controller.updateCurvePoint(id: 1, temperature: 90, fanFraction: 0.5)
        let again = make(FakeMac())
        XCTAssertEqual(again.curves.map(\.name), ["My curve", "Night"])
        XCTAssertEqual(again.customCurve.last?.fanFraction, 0.5)
        again.useCurve(first)
        XCTAssertEqual(again.customCurve, old)
        XCTAssertEqual(again.mode, .custom)
        again.removeCurve(first)
        again.removeCurve(again.activeCurveID)
        XCTAssertEqual(again.curves.map(\.name), ["Night"], "The last one cannot be removed")
        XCTAssertEqual(again.customCurve.last?.fanFraction, 0.5)
    }

    // MARK: - Busy apps, the day and the chip

    func testBusyAppsFindsWorkAndGroupsHelpers() {
        XCTAssertEqual(BusyApps.app(at: "/Applications/Chrome.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper"), "/Applications/Chrome.app")
        XCTAssertEqual(BusyApps.name(of: "/Applications/Chrome.app"), "Chrome")
        let reader = BusyApps()
        XCTAssertTrue(reader.measure().isEmpty)
        let end = Date().addingTimeInterval(0.5)
        var x = 0.0
        while Date() < end { x += sin(x) }
        let mine = reader.measure().filter { $0.name.contains("xctest") || $0.name == "Xcode" }.map(\.percent).reduce(0, +)
        XCTAssertGreaterThan(mine, 70)
        XCTAssertLessThan(mine, 130, "One busy thread is one core")
    }

    func testTheDayIsKeptForTwentyFourHoursAndSaved() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vane-\(UUID().uuidString)/day.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let start = at(8)
        var day = DayHistory(url: url, now: start)
        let app = BusyApp(id: "x", name: "Resolve", percent: 90)
        for reading in 0..<(26 * 60 * 2) {
            _ = day.add(temperature: reading % 2 == 0 ? 50 : 70, rpm: reading % 2 == 0 ? 1000 : 3000, app: app, at: start.addingTimeInterval(Double(reading) * 30))
        }
        day.finish()
        let end = start.addingTimeInterval(26 * 3600)
        let again = DayHistory(url: url, now: end)
        XCTAssertEqual(again.minutes.count, 1440, accuracy: 1)
        XCTAssertEqual(again.minutes.last?.maxTemp, 70)
        XCTAssertEqual(again.minutes.last?.averageRPM, 2000)
        XCTAssertEqual(again.minutes.last?.app, "Resolve")
        XCTAssertTrue(DayHistory(url: url, now: end.addingTimeInterval(48 * 3600)).minutes.isEmpty)
        try Data("broken".utf8).write(to: url)
        XCTAssertTrue(DayHistory(url: url, now: end).minutes.isEmpty)
    }

    func testChipIsRead() {
        let chip = ChipInfo.current
        print("chip: \(chip)")
        XCTAssertEqual(ChipInfo.shortName("Apple M5 Pro"), "M5 Pro")
        XCTAssertNil(ChipInfo.shortName("Intel(R) Core(TM) i7"))
        XCTAssertFalse(chip.cpuCores.isEmpty)
    }

    // MARK: - History

    func testHistoryHoldsMoreThanNinetySeconds() async {
        let controller = make(FakeMac())
        for _ in 0..<200 { controller.sample() }
        XCTAssertGreaterThan(Double(controller.history.count - 1) * PollingTier.active.interval, 95)
    }
}
