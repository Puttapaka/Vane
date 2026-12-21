// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import Foundation

/// Operating mode for fan control.
public enum FanMode: String, CaseIterable, Identifiable, Sendable, Codable {
    case auto
    case silent
    case boost
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto: "Auto"
        case .silent: "Silent"
        case .boost: "Boost"
        case .custom: "Custom"
        }
    }

    public var summary: String {
        switch self {
        case .auto: "macOS decides the speed"
        case .silent: "Stays slow until the Mac is hot"
        case .boost: "Full speed"
        case .custom: "Follows your curve"
        }
    }
}

/// Live telemetry for a single physical (or simulated) fan.
public struct FanState: Identifiable, Sendable, Equatable {
    public let id: Int
    public var label: String
    public var currentRPM: Double
    public var targetRPM: Double
    public var minRPM: Double
    public var maxRPM: Double
    public var isManual: Bool

    public init(
        id: Int,
        label: String,
        currentRPM: Double,
        targetRPM: Double,
        minRPM: Double,
        maxRPM: Double,
        isManual: Bool
    ) {
        self.id = id
        self.label = label
        self.currentRPM = currentRPM
        self.targetRPM = targetRPM
        self.minRPM = minRPM
        self.maxRPM = maxRPM
        self.isManual = isManual
    }

    /// Normalized current speed in [0, 1].
    public var currentFraction: Double {
        guard maxRPM > minRPM else { return 0 }
        return max(0, min(1, (currentRPM - minRPM) / (maxRPM - minRPM)))
    }

    /// Normalized target speed in [0, 1].
    public var targetFraction: Double {
        guard maxRPM > minRPM else { return 0 }
        return max(0, min(1, (targetRPM - minRPM) / (maxRPM - minRPM)))
    }

    /// Clamps any requested RPM strictly within hardware bounds.
    public func clamp(_ rpm: Double) -> Double {
        guard maxRPM >= minRPM else { return minRPM }
        return max(minRPM, min(maxRPM, rpm))
    }

    /// Converts a normalized fraction [0, 1] to a clamped RPM value.
    public func rpm(forFraction fraction: Double) -> Double {
        let clamped = max(0, min(1, fraction))
        return minRPM + clamped * (maxRPM - minRPM)
    }
}

/// Live temperature reading for an individual hardware thermal zone.
public struct ThermalSensor: Identifiable, Sendable, Equatable {
    public let id: String
    public let label: String
    public let celsius: Double
    public let maxNominal: Double

    public init(id: String, label: String, celsius: Double, maxNominal: Double = 100) {
        self.id = id
        self.label = label
        self.celsius = celsius
        self.maxNominal = maxNominal
    }

    public var fraction: Double {
        max(0, min(1, celsius / maxNominal))
    }
}

/// A single draggable control point on the temperature -> fan speed curve.
public struct CurvePoint: Identifiable, Sendable, Equatable, Codable {
    public let id: Int
    public var temperature: Double // °C, typically 30...100
    public var fanFraction: Double // 0...1

    public init(id: Int, temperature: Double, fanFraction: Double) {
        self.id = id
        self.temperature = temperature
        self.fanFraction = max(0, min(1, fanFraction))
    }
}

/// A single historical sample stored in a fixed-capacity ring buffer.
public struct TelemetrySample: Sendable, Equatable {
    public let timestamp: Date
    public let maxTemp: Double
    public let averageRPM: Double
    public let averageFraction: Double

    public init(timestamp: Date, maxTemp: Double, averageRPM: Double, averageFraction: Double) {
        self.timestamp = timestamp
        self.maxTemp = maxTemp
        self.averageRPM = averageRPM
        self.averageFraction = averageFraction
    }
}

/// Fixed-capacity ring buffer for constant-memory telemetry history.
public struct RingBuffer<Element: Sendable>: Sendable {
    private var storage: [Element?]
    private var writeIndex: Int = 0
    public private(set) var count: Int = 0
    public let capacity: Int

    public init(capacity: Int) {
        precondition(capacity > 0, "RingBuffer capacity must be positive")
        self.capacity = capacity
        self.storage = Array(repeating: nil, count: capacity)
    }

    public mutating func append(_ element: Element) {
        storage[writeIndex] = element
        writeIndex = (writeIndex + 1) % capacity
        if count < capacity {
            count += 1
        }
    }

    /// Returns elements in chronological order (oldest first).
    public func elements() -> [Element] {
        guard count > 0 else { return [] }
        var result: [Element] = []
        result.reserveCapacity(count)
        let start = count < capacity ? 0 : writeIndex
        for offset in 0..<count {
            let idx = (start + offset) % capacity
            if let value = storage[idx] {
                result.append(value)
            }
        }
        return result
    }

    public mutating func clear() {
        storage = Array(repeating: nil, count: capacity)
        writeIndex = 0
        count = 0
    }
}

/// How Vane is currently connected to hardware.
public enum HardwareStatus: Sendable, Equatable {
    case liveSMC
    case simulated(reason: String)

    public var isSimulated: Bool {
        if case .simulated = self { return true }
        return false
    }

    public var shortLabel: String {
        switch self {
        case .liveSMC: "Hardware"
        case .simulated: "Preview"
        }
    }
}

/// Temperature display unit preference.
public enum TemperatureUnit: String, CaseIterable, Identifiable, Sendable, Codable {
    case celsius
    case fahrenheit

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .celsius: "°C"
        case .fahrenheit: "°F"
        }
    }

    public func convert(_ celsius: Double) -> Double {
        switch self {
        case .celsius: celsius
        case .fahrenheit: celsius * 9.0 / 5.0 + 32.0
        }
    }

    public func format(_ celsius: Double, decimals: Int = 1) -> String {
        let value = convert(celsius)
        if decimals == 0 {
            return "\(Int(value.rounded()))°"
        }
        return String(format: "%.\(decimals)f°", value)
    }
}

/// Menu bar status item presentation style.
public enum MenuBarStyle: String, CaseIterable, Identifiable, Sendable, Codable {
    case both
    case rpmOnly
    case tempOnly
    case iconOnly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .both: "Speed and temperature"
        case .rpmOnly: "Speed"
        case .tempOnly: "Temperature"
        case .iconOnly: "Icon only"
        }
    }
}

/// Sensor driving the custom fan curve.
public enum CurveSensorSource: String, CaseIterable, Identifiable, Sendable, Codable {
    case peak
    case cpu
    case gpu
    case soc

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .peak: "Peak"
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .soc: "SoC"
        }
    }
}

/// Thermal severity bucket used to tint the single dynamic accent.
public enum ThermalBand: Sendable, Equatable {
    case cool
    case warm
    case high

    public static func from(celsius: Double) -> ThermalBand {
        if celsius < 55 { return .cool }
        if celsius < 75 { return .warm }
        return .high
    }
}
