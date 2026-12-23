// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import XCTest
@testable import VaneCore

final class VaneCoreTests: XCTestCase {
    func testRingBufferWrapsChronologically() {
        var buffer = RingBuffer<Int>(capacity: 3)
        XCTAssertEqual(buffer.elements(), [])
        buffer.append(1)
        buffer.append(2)
        buffer.append(3)
        XCTAssertEqual(buffer.elements(), [1, 2, 3])
        buffer.append(4)
        XCTAssertEqual(buffer.elements(), [2, 3, 4])
        buffer.append(5)
        XCTAssertEqual(buffer.elements(), [3, 4, 5])
        XCTAssertEqual(buffer.count, 3)
    }

    func testThermalCurveInterpolationAndClamping() {
        let points = [
            CurvePoint(id: 0, temperature: 40, fanFraction: 0.0),
            CurvePoint(id: 1, temperature: 80, fanFraction: 1.0)
        ]

        XCTAssertEqual(ThermalCurve.evaluate(temperature: 25, points: points), 0.0, accuracy: 0.0001)
        XCTAssertEqual(ThermalCurve.evaluate(temperature: 60, points: points), 0.5, accuracy: 0.0001)
        XCTAssertEqual(ThermalCurve.evaluate(temperature: 95, points: points), 1.0, accuracy: 0.0001)
    }

    func testFanStateClampingAndFractionConversion() {
        let fan = FanState(
            id: 0,
            label: "Left fan",
            currentRPM: 3000,
            targetRPM: 3000,
            minRPM: 1000,
            maxRPM: 5000,
            isManual: false
        )

        XCTAssertEqual(fan.currentFraction, 0.5, accuracy: 0.0001)
        XCTAssertEqual(fan.clamp(500), 1000)
        XCTAssertEqual(fan.clamp(9000), 5000)
        XCTAssertEqual(fan.rpm(forFraction: 0.25), 2000, accuracy: 0.0001)
        XCTAssertEqual(fan.rpm(forFraction: 1.5), 5000, accuracy: 0.0001)
    }

    func testThermalBandThresholds() {
        XCTAssertEqual(ThermalBand.from(celsius: 42), .cool)
        XCTAssertEqual(ThermalBand.from(celsius: 65), .warm)
        XCTAssertEqual(ThermalBand.from(celsius: 81), .high)
    }

    func testTemperatureUnitConversion() {
        XCTAssertEqual(TemperatureUnit.fahrenheit.convert(0), 32.0, accuracy: 0.01)
        XCTAssertEqual(TemperatureUnit.fahrenheit.convert(100), 212.0, accuracy: 0.01)
        XCTAssertEqual(TemperatureUnit.celsius.format(46.2, decimals: 0), "46°")
        XCTAssertEqual(TemperatureUnit.fahrenheit.format(0, decimals: 0), "32°")
    }

    func testSMCKeyDataLayoutIs80Bytes() {
        XCTAssertEqual(SMCClient.keyDataStride, 80)
    }

    func testSMCDecodingFormats() {
        // flt (little-endian IEEE 754 float 2400.0)
        var value: Float = 2400.0
        let fltBytes = withUnsafeBytes(of: &value) { Array($0) }
        XCTAssertEqual(
            SMCClient.decode(typeCode: SMCClient.fourCharCode("flt "), bytes: fltBytes) ?? -1,
            2400.0,
            accuracy: 0.01
        )

        // fpe2 (14.2 fixed point: 1200.5 * 4 = 4802 = 0x12C2)
        XCTAssertEqual(
            SMCClient.decode(typeCode: SMCClient.fourCharCode("fpe2"), bytes: [0x12, 0xC2]) ?? -1,
            1200.5,
            accuracy: 0.01
        )

        // sp78 (signed 7.8 fixed point: 52.5 * 256 = 13440 = 0x3480)
        XCTAssertEqual(
            SMCClient.decode(typeCode: SMCClient.fourCharCode("sp78"), bytes: [0x34, 0x80]) ?? -1,
            52.5,
            accuracy: 0.01
        )

        // ui8
        XCTAssertEqual(SMCClient.decode(typeCode: SMCClient.fourCharCode("ui8 "), bytes: [1]), 1.0)

        // ui16
        XCTAssertEqual(SMCClient.decode(typeCode: SMCClient.fourCharCode("ui16"), bytes: [0x01, 0x2C]), 300.0)
    }

    func testCurvePointsCannotCrossNeighbours() {
        let moved = ThermalCurve.moving(2, toTemperature: 99, fanFraction: 0.1, in: ThermalCurve.defaultPoints)
        XCTAssertEqual(moved.map(\.id), [0, 1, 2, 3])
        XCTAssertEqual(moved[2].temperature, 90, accuracy: 0.001)
        XCTAssertEqual(moved[2].fanFraction, 0.30, accuracy: 0.001)
        for (cooler, hotter) in zip(moved, moved.dropFirst()) {
            XCTAssertLessThan(cooler.temperature, hotter.temperature)
            XCTAssertLessThanOrEqual(cooler.fanFraction, hotter.fanFraction)
        }
    }

    /// Runs the real install script in a private folder with the current user standing in for root.
    func testInstallScriptStagesSafely() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("vane test \(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("it's a helper")
        try Data("#!/bin/sh\n".utf8).write(to: source)
        let installDir = root.appendingPathComponent("Application Support")
        let sudoers = root.appendingPathComponent("rule")

        let script = PrivilegedWriter.installScript(
            bundledPath: source.path,
            installDir: installDir.path,
            sudoersPath: sudoers.path,
            owner: "\(getuid())",
            group: "\(getgid())"
        )
        XCTAssertFalse(PrivilegedWriter.installScript(bundledPath: "/x").contains("/tmp"))

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.standardOutput = Pipe()
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)

        let helper = installDir.appendingPathComponent("vane-smc-helper").path
        XCTAssertEqual(try fm.attributesOfItem(atPath: helper)[.posixPermissions] as? Int, 0o755)
        XCTAssertEqual(try fm.attributesOfItem(atPath: sudoers.path)[.posixPermissions] as? Int, 0o440)
        XCTAssertEqual(
            try String(contentsOf: sudoers, encoding: .utf8),
            "%admin ALL=(root) NOPASSWD: /Library/Application\\ Support/Vane/vane-smc-helper\n"
        )
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: installDir.path), ["vane-smc-helper"])
    }
}

extension VaneCoreTests {
    @MainActor
    func testWakeRestoresLatestSelectionAfterFirmwareReset() {
        let controller = FanController(batteryPower: { false }, simulate: true)
        for mode in [FanMode.boost, .custom, .silent, .boost, .auto] {
            controller.select(mode)
            controller.handleSystemWake()
            controller.handleSystemWake()
            XCTAssertEqual(controller.mode, mode)
            XCTAssertEqual(controller.fans.count, 2)
            for fan in controller.fans {
                XCTAssertEqual(fan.isManual, mode != .auto)
                if mode == .boost { XCTAssertEqual(fan.targetRPM, fan.maxRPM) }
            }
        }
    }

    @MainActor
    func testBatterySelectionSurvivesUntilNextUnplug() {
        final class Power { var onBattery: Bool? = false }
        let power = Power()
        let controller = FanController(batteryPower: { power.onBattery }, simulate: true)
        controller.autoOnBattery = true
        defer { controller.autoOnBattery = false }
        controller.select(.boost)
        power.onBattery = true
        controller.handleSystemWake()
        XCTAssertEqual(controller.mode, .auto)
        controller.select(.custom)
        power.onBattery = nil
        controller.handleSystemWake()
        power.onBattery = true
        controller.handleSystemWake()
        XCTAssertEqual(controller.mode, .custom)
        power.onBattery = false
        controller.handleSystemWake()
        power.onBattery = true
        controller.handleSystemWake()
        XCTAssertEqual(controller.mode, .auto)
    }

    @MainActor
    func testWakeDuringCooldownAndManualOverride() {
        let controller = FanController(batteryPower: { false }, simulate: true)
        controller.select(.auto)
        controller.setTargetRPM(3100, forFan: 0)
        controller.triggerCooldown()
        controller.handleSystemWake()
        XCTAssertTrue(controller.fans.allSatisfy { $0.targetRPM == $0.maxRPM })
        controller.cancelCooldown(restorePrevious: true)
        controller.handleSystemWake()
        XCTAssertEqual(controller.fans[0].targetRPM, 3100)
        XCTAssertFalse(controller.fans[1].isManual)
        controller.triggerCooldown()
        controller.setAllFans(fraction: 0.5)
        XCTAssertEqual(controller.cooldownSecondsRemaining, 0)
        controller.handleSystemWake()
        XCTAssertTrue(controller.fans.allSatisfy { $0.targetRPM == $0.rpm(forFraction: 0.5) })
        controller.select(.auto)
    }
}
