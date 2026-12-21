// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import Foundation
import IOKit

// Tiny privileged helper for writing AppleSMC fan keys.
// Usage:
//   vane-smc-helper auto <fanIndex>
//   vane-smc-helper set <fanIndex> <rpm>

private let kSMCHandleYPCEvent: UInt32 = 2
private let kSMCReadKey: UInt8 = 5
private let kSMCWriteKey: UInt8 = 6
private let kSMCGetKeyInfo: UInt8 = 9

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

// Exact 80-byte C ABI layout matching AppleSMC.kext `SMCKeyData_t`.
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

private func fourCharCode(_ s: String) -> UInt32 {
    s.utf8.prefix(4).reduce(0) { ($0 << 8) | UInt32($1) }
}

private func callSMC(_ conn: io_connect_t, _ input: inout SMCKeyData, _ output: inout SMCKeyData) -> kern_return_t {
    var outSize = MemoryLayout<SMCKeyData>.stride
    return IOConnectCallStructMethod(
        conn,
        kSMCHandleYPCEvent,
        &input,
        MemoryLayout<SMCKeyData>.stride,
        &output,
        &outSize
    )
}

private func keyInfo(_ conn: io_connect_t, _ key: String) -> SMCKeyDataKeyInfo? {
    var inp = SMCKeyData()
    inp.key = fourCharCode(key)
    inp.data8 = kSMCGetKeyInfo
    var out = SMCKeyData()
    guard callSMC(conn, &inp, &out) == kIOReturnSuccess else { return nil }
    return out.keyInfo
}

private func readKey(_ conn: io_connect_t, _ key: String) -> (UInt32, [UInt8])? {
    guard let info = keyInfo(conn, key), info.dataSize > 0, info.dataSize <= 32 else { return nil }
    var inp = SMCKeyData()
    inp.key = fourCharCode(key)
    inp.keyInfo.dataSize = info.dataSize
    inp.data8 = kSMCReadKey
    var out = SMCKeyData()
    guard callSMC(conn, &inp, &out) == kIOReturnSuccess else { return nil }
    let bytes = withUnsafeBytes(of: out.bytes) { Array($0.prefix(Int(info.dataSize))) }
    return (info.dataType, bytes)
}

private func decodeDouble(_ typeCode: UInt32, _ bytes: [UInt8]) -> Double? {
    if typeCode == fourCharCode("flt "), bytes.count == 4 {
        let bits = UInt32(bytes[0]) | (UInt32(bytes[1]) << 8) | (UInt32(bytes[2]) << 16) | (UInt32(bytes[3]) << 24)
        return Double(Float(bitPattern: bits))
    }
    if typeCode == fourCharCode("fpe2"), bytes.count == 2 {
        return Double((UInt16(bytes[0]) << 8) | UInt16(bytes[1])) / 4.0
    }
    if typeCode == fourCharCode("ui8 "), !bytes.isEmpty {
        return Double(bytes[0])
    }
    return nil
}

private func writeBytes(_ conn: io_connect_t, _ key: String, _ payload: [UInt8]) -> Bool {
    guard let info = keyInfo(conn, key), Int(info.dataSize) == payload.count else { return false }
    var inp = SMCKeyData()
    inp.key = fourCharCode(key)
    inp.keyInfo.dataSize = info.dataSize
    inp.data8 = kSMCWriteKey
    withUnsafeMutableBytes(of: &inp.bytes) { buf in
        for (idx, byte) in payload.enumerated() {
            buf[idx] = byte
        }
    }
    var out = SMCKeyData()
    return callSMC(conn, &inp, &out) == kIOReturnSuccess
}

let args = CommandLine.arguments
guard args.count >= 3, let fanIndex = Int(args[2]), (0...9).contains(fanIndex) else {
    fputs("Usage: vane-smc-helper <auto|set> <fanIndex> [rpm]\n", stderr)
    exit(2)
}

let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
guard service != 0 else {
    fputs("AppleSMC service not found\n", stderr)
    exit(1)
}
defer { IOObjectRelease(service) }

var conn: io_connect_t = 0
guard IOServiceOpen(service, mach_task_self_, 0, &conn) == kIOReturnSuccess else {
    fputs("Failed to open AppleSMC\n", stderr)
    exit(1)
}
defer { IOServiceClose(conn) }

let command = args[1]
// Apple Silicon Macs use lowercase `F{i}md`; older Intel Macs use `F{i}Md`.
let modeKey = keyInfo(conn, "F\(fanIndex)md") != nil ? "F\(fanIndex)md" : "F\(fanIndex)Md"

if command == "auto" {
    let ok = writeBytes(conn, modeKey, [0])
    if !ok {
        fputs("Failed to write \(modeKey)=0\n", stderr)
    }
    exit(ok ? 0 : 1)
} else if command == "set", args.count >= 4, let requestedRPM = Double(args[3]), requestedRPM.isFinite {
    // Never guess limits: without the hardware's own range, refuse to write.
    guard let minRPM = readKey(conn, "F\(fanIndex)Mn").flatMap({ decodeDouble($0.0, $0.1) }),
          let maxRPM = readKey(conn, "F\(fanIndex)Mx").flatMap({ decodeDouble($0.0, $0.1) }),
          minRPM > 0, maxRPM > minRPM else {
        fputs("Fan \(fanIndex) speed range unavailable\n", stderr)
        exit(1)
    }
    let clamped = max(minRPM, min(maxRPM, requestedRPM))

    let modeOK = writeBytes(conn, modeKey, [1])
    if !modeOK {
        fputs("Warning: failed to write \(modeKey)=1\n", stderr)
    }
    guard let targetInfo = keyInfo(conn, "F\(fanIndex)Tg") else {
        fputs("Target key unavailable\n", stderr)
        exit(1)
    }

    let ok: Bool
    if targetInfo.dataType == fourCharCode("flt ") && targetInfo.dataSize == 4 {
        var f = Float(clamped)
        let bytes = withUnsafeBytes(of: &f) { Array($0) }
        ok = writeBytes(conn, "F\(fanIndex)Tg", bytes)
    } else if targetInfo.dataType == fourCharCode("fpe2") && targetInfo.dataSize == 2 {
        let raw = UInt16(clamped * 4.0)
        ok = writeBytes(conn, "F\(fanIndex)Tg", [UInt8(raw >> 8), UInt8(raw & 0xFF)])
    } else {
        fputs("Unsupported target key format\n", stderr)
        exit(1)
    }
    if !ok {
        fputs("Failed to write F\(fanIndex)Tg=\(Int(clamped.rounded()))\n", stderr)
    }
    exit((modeOK && ok) ? 0 : 1)
} else {
    fputs("Invalid arguments\n", stderr)
    exit(2)
}
