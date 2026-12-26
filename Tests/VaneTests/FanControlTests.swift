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
            return FanState(id: id, label: "Fan \(id)", currentRPM: target ?? 0, targetRPM: target ?? 1000, minRPM: 1000, maxRPM: 5000, isManual: target != nil)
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
    private let keys = ["vane.mode", "vane.customCurve", "vane.autoSafetyOverride", "vane.autoOnBattery", "vane.curveSensorSource"]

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
            var log: [String] = []
            for _ in 0..<40 {
                let action = Int.random(in: 0..<10, using: &random)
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
                case 8: mac.temperature = .random(in: 35...99, using: &random)
                default: controller.sample()
                }
                await controller.finishWrites()
                let state = "round \(round): \(log.joined(separator: " "))"
                for id in 0..<mac.fanCount {
                    if controller.cooldownSecondsRemaining > 0 || controller.mode == .boost {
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

    // MARK: - History

    func testHistoryHoldsMoreThanNinetySeconds() async {
        let controller = make(FakeMac())
        for _ in 0..<200 { controller.sample() }
        XCTAssertGreaterThan(Double(controller.history.count - 1) * PollingTier.active.interval, 95)
    }
}
