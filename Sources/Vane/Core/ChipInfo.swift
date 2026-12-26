// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import Darwin
import Foundation
import IOKit

/// What this Mac's chip is called and how many cores it has.
public struct ChipInfo: Sendable, Equatable {
    /// Such as "M5 Pro". Nil when unknown.
    public let name: String?
    /// Processor cores, fastest kind first.
    public let cpuCores: [Int]
    public let gpuCores: Int?

    public init(name: String?, cpuCores: [Int], gpuCores: Int?) {
        self.name = name
        self.cpuCores = cpuCores
        self.gpuCores = gpuCores
    }

    public static let current = ChipInfo(
        name: text("machdep.cpu.brand_string").flatMap(shortName),
        cpuCores: (0..<(number("hw.nperflevels") ?? 0)).compactMap { number("hw.perflevel\($0).physicalcpu") }.filter { $0 > 0 },
        gpuCores: readGPUCores()
    )

    static func shortName(_ brand: String) -> String? {
        guard brand.hasPrefix("Apple ") else { return nil }
        return String(brand.dropFirst(6))
    }

    private static func text(_ key: String) -> String? {
        var size = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(key, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
    }

    private static func number(_ key: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(key, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }

    private static func readGPUCores() -> Int? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, "gpu-core-count" as CFString, kCFAllocatorDefault, 0)
        return (value?.takeRetainedValue() as? NSNumber)?.intValue
    }
}
