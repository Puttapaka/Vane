// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import Foundation
import IOKit

/// Minimal, zero-allocation AppleSMC client for reading fans and thermal sensors on macOS.
public final class SMCClient: @unchecked Sendable {
    public enum SMCError: Error, Sendable {
        case serviceNotFound
        case openFailed(kern_return_t)
        case callFailed(kern_return_t)
        case keyNotFound
        case unsupportedType(String)
    }

    // Kernel selector and SMC commands from AppleSMC.kext
    private static let kSMCHandleYPCEvent: UInt32 = 2
    private static let kSMCReadKey: UInt8 = 5
    private static let kSMCWriteKey: UInt8 = 6
    private static let kSMCGetKeyInfo: UInt8 = 9

    private struct SMCKeyDataVers {
        var major: UInt8 = 0
        var minor: UInt8 = 0
        var build: UInt8 = 0
        var reserved: UInt8 = 0
        var release: UInt16 = 0
    }

    private struct SMCKeyDataPLimit {
        var version: UInt16 = 0
        var length: UInt16 = 0
        var cpuPLimit: UInt32 = 0
        var gpuPLimit: UInt32 = 0
        var memPLimit: UInt32 = 0
    }

    private struct SMCKeyDataKeyInfo {
        var dataSize: UInt32 = 0
        var dataType: UInt32 = 0
        var dataAttributes: UInt8 = 0
        var pad0: UInt8 = 0
        var pad1: UInt8 = 0
        var pad2: UInt8 = 0
    }

    private typealias SMCBytes = (
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
    )

    /// Exact 80-byte C ABI layout matching AppleSMC.kext `SMCKeyData_t`.
    private struct SMCKeyData {
        var key: UInt32 = 0
        var vers = SMCKeyDataVers()
        var pLimitData = SMCKeyDataPLimit()
        var keyInfo = SMCKeyDataKeyInfo()
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var pad: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: SMCBytes = (
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0
        )
    }

    /// Exposed for layout verification tests; AppleSMC requires exactly 80 bytes.
    public static var keyDataStride: Int { MemoryLayout<SMCKeyData>.stride }

    private var connection: io_connect_t = 0
    public private(set) var isOpen: Bool = false

    public init() {}

    deinit {
        close()
    }

    public func open() throws {
        guard !isOpen else { return }
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("AppleSMC")
        )
        guard service != 0 else {
            throw SMCError.serviceNotFound
        }
        defer { IOObjectRelease(service) }

        var conn: io_connect_t = 0
        let result = IOServiceOpen(service, mach_task_self_, 0, &conn)
        guard result == kIOReturnSuccess else {
            throw SMCError.openFailed(result)
        }
        self.connection = conn
        self.isOpen = true
    }

    public func close() {
        if isOpen {
            IOServiceClose(connection)
            connection = 0
            isOpen = false
        }
    }

    public func readDouble(_ key: String) -> Double? {
        guard isOpen, let (typeCode, bytes) = try? readKeyRaw(key) else { return nil }
        return Self.decode(typeCode: typeCode, bytes: bytes)
    }

    public func readInt(_ key: String) -> Int? {
        guard isOpen, let (typeCode, bytes) = try? readKeyRaw(key) else { return nil }
        guard let value = Self.decode(typeCode: typeCode, bytes: bytes) else { return nil }
        return Int(value.rounded())
    }

    /// Reads all detected fans from AppleSMC.
    public func readFans() -> [FanState] {
        guard isOpen, let fanCount = readInt("FNum"), fanCount > 0 else { return [] }
        var fans: [FanState] = []
        fans.reserveCapacity(fanCount)

        for i in 0..<fanCount {
            let actual = readDouble("F\(i)Ac") ?? 0
            let minRPM = readDouble("F\(i)Mn") ?? 1000
            let maxRPM = readDouble("F\(i)Mx") ?? 6000
            let target = readDouble("F\(i)Tg") ?? actual
            // Apple Silicon uses lowercase `F{i}md`; older Intel Macs use `F{i}Md`.
            let modeVal = readInt("F\(i)md") ?? readInt("F\(i)Md") ?? 0
            let label: String
            if fanCount == 1 {
                label = "System fan"
            } else if i == 0 {
                label = "Left fan"
            } else if i == 1 {
                label = "Right fan"
            } else {
                label = "Fan \(i + 1)"
            }

            fans.append(
                FanState(
                    id: i,
                    label: label,
                    currentRPM: max(0, actual),
                    targetRPM: max(minRPM, min(maxRPM, target)),
                    minRPM: minRPM,
                    maxRPM: max(minRPM + 100, maxRPM),
                    isManual: modeVal == 1
                )
            )
        }
        return fans
    }

    /// Reads representative Apple Silicon (and Intel fallback) temperature sensors.
    public func readThermalSensors() -> [ThermalSensor] {
        guard isOpen else { return [] }

        let cpuKeys = [
            "Tp00", "Tp04", "Tp0C", "Tp0G", "Tp0O", "Te04", "Te08", "Te0C", "Te0R",
            "Tp09", "Tp0T", "Tp01", "Tp05", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0X", "Tp0b",
            "TC0P", "TC0F"
        ]
        let gpuKeys = [
            "Tg04", "Tg0C", "Tg0G", "Tg0K", "Tg0O", "Tg0R", "Tg0U", "Tg0X",
            "Tg12", "Tg16", "Tg1A", "Tg1I", "Tg1M", "Tg1Y", "Tg1c", "Tg1g", "Tg1o", "Tg1s",
            "Tg05", "Tg0D", "Tg0L", "Tg0T", "TG0P", "TG0D"
        ]
        let socKeys = ["TSCD", "TSDD", "TW0P", "TfC0", "TfC1", "Ts0P", "Ts0S"]
        let batteryKeys = ["TB0T", "TB1T", "TB2T"]

        var sensors: [ThermalSensor] = []

        if let cpuTemp = maxValidTemperature(for: cpuKeys) {
            sensors.append(ThermalSensor(id: "cpu", label: "CPU", celsius: cpuTemp, maxNominal: 105))
        }
        if let gpuTemp = maxValidTemperature(for: gpuKeys) {
            sensors.append(ThermalSensor(id: "gpu", label: "GPU", celsius: gpuTemp, maxNominal: 100))
        }
        if let socTemp = averageValidTemperature(for: socKeys) {
            sensors.append(ThermalSensor(id: "soc", label: "SoC", celsius: socTemp, maxNominal: 100))
        }
        if let batTemp = maxValidTemperature(for: batteryKeys) {
            sensors.append(ThermalSensor(id: "battery", label: "Battery", celsius: batTemp, maxNominal: 50))
        }
        return sensors
    }

    private func maxValidTemperature(for keys: [String]) -> Double? {
        var best: Double?
        for key in keys {
            if let value = readDouble(key), value > 10 && value < 125 {
                if let current = best {
                    best = max(current, value)
                } else {
                    best = value
                }
            }
        }
        return best
    }

    private func averageValidTemperature(for keys: [String]) -> Double? {
        var sum = 0.0
        var count = 0
        for key in keys {
            if let value = readDouble(key), value > 10 && value < 125 {
                sum += value
                count += 1
            }
        }
        guard count > 0 else { return nil }
        return sum / Double(count)
    }

    private func readKeyRaw(_ key: String) throws -> (UInt32, [UInt8]) {
        let code = Self.fourCharCode(key)
        var input = SMCKeyData()
        input.key = code
        input.data8 = Self.kSMCGetKeyInfo

        var output = SMCKeyData()
        try callSMC(input: &input, output: &output)

        let dataSize = Int(output.keyInfo.dataSize)
        let dataType = output.keyInfo.dataType
        guard dataSize > 0 && dataSize <= 32 else {
            throw SMCError.keyNotFound
        }

        input = SMCKeyData()
        input.key = code
        input.keyInfo.dataSize = UInt32(dataSize)
        input.data8 = Self.kSMCReadKey
        output = SMCKeyData()
        try callSMC(input: &input, output: &output)

        let bytes = withUnsafeBytes(of: output.bytes) { Array($0.prefix(dataSize)) }
        return (dataType, bytes)
    }

    private func callSMC(input: inout SMCKeyData, output: inout SMCKeyData) throws {
        let inputSize = MemoryLayout<SMCKeyData>.stride
        var outputSize = MemoryLayout<SMCKeyData>.stride
        let kr = IOConnectCallStructMethod(
            connection,
            Self.kSMCHandleYPCEvent,
            &input,
            inputSize,
            &output,
            &outputSize
        )
        guard kr == kIOReturnSuccess else {
            throw SMCError.callFailed(kr)
        }
    }

    /// Public helper for unit-testing SMC byte decoding.
    public static func decode(typeCode: UInt32, bytes: [UInt8]) -> Double? {
        let flt = fourCharCode("flt ")
        let fpe2 = fourCharCode("fpe2")
        let sp78 = fourCharCode("sp78")
        let ui8 = fourCharCode("ui8 ")
        let ui16 = fourCharCode("ui16")
        let ui32 = fourCharCode("ui32")

        switch typeCode {
        case flt where bytes.count == 4:
            let bits = UInt32(bytes[0])
                | (UInt32(bytes[1]) << 8)
                | (UInt32(bytes[2]) << 16)
                | (UInt32(bytes[3]) << 24)
            let value = Double(Float(bitPattern: bits))
            return value.isFinite ? value : nil
        case fpe2 where bytes.count == 2:
            let raw = (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
            return Double(raw) / 4.0
        case sp78 where bytes.count == 2:
            let raw = Int16(bitPattern: (UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
            return Double(raw) / 256.0
        case ui8 where bytes.count >= 1:
            return Double(bytes[0])
        case ui16 where bytes.count >= 2:
            return Double((UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
        case ui32 where bytes.count >= 4:
            let val = (UInt32(bytes[0]) << 24)
                | (UInt32(bytes[1]) << 16)
                | (UInt32(bytes[2]) << 8)
                | UInt32(bytes[3])
            return Double(val)
        default:
            return nil
        }
    }

    public static func fourCharCode(_ string: String) -> UInt32 {
        var result: UInt32 = 0
        for byte in string.utf8.prefix(4) {
            result = (result << 8) | UInt32(byte)
        }
        return result
    }
}
