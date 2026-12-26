// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import CoreGraphics
import Foundation

/// Something solid standing in the airflow: a rounded rectangle.
public struct AirflowPart: Sendable, Equatable {
    public var center: CGPoint
    public var size: CGSize
    public var corner: CGFloat
    /// Nil for parts without a sensor: air goes around them but takes no heat from them.
    public var celsius: Double?
    /// A thin heat sink plate. Air slips between plates instead of swinging wide around them.
    public var isFin: Bool
    /// The air heading for this point divides around the part. Usually the centre; stacked parts move it towards
    /// each other so less air squeezes between them.
    public var divide: CGPoint

    public init(center: CGPoint, size: CGSize, corner: CGFloat, celsius: Double?, isFin: Bool = false, divide: CGPoint? = nil) {
        self.center = center
        self.size = size
        self.corner = corner
        self.celsius = celsius
        self.isFin = isFin
        self.divide = divide ?? center
    }

    /// Distance from the edge; negative inside.
    public func distance(to point: CGPoint) -> CGFloat {
        let round = min(corner, min(size.width, size.height) / 2)
        let x = abs(point.x - center.x) - size.width / 2 + round
        let y = abs(point.y - center.y) - size.height / 2 + round
        let outside = (max(x, 0) * max(x, 0) + max(y, 0) * max(y, 0)).squareRoot()
        return outside + min(max(x, y), 0) - round
    }
}

/// The air in the tunnel, sampled on a grid.
public struct AirField: Sendable, Equatable {
    public let columns: Int
    public let rows: Int
    /// Row by row from the top left. In each sample:
    /// - x: which stream of air this is, from -1 at one edge of the intake to 1 at the other. It stays the same all
    ///   the way along a stream.
    /// - y: how warm the air is, in degrees.
    /// - z: how much air there is, from 0 to 1. Always 0 inside a part.
    /// - w: which fan moves it.
    public let samples: [SIMD4<Float>]

    public init(columns: Int, rows: Int, samples: [SIMD4<Float>]) {
        self.columns = columns
        self.rows = rows
        self.samples = samples
    }

    public subscript(column: Int, row: Int) -> SIMD4<Float> { samples[row * columns + column] }
}

/// Works out the air in the tunnel. Air goes around parts, through the gaps between them, and picks up their heat.
///
/// Streams are contours of a stream function. Near a part the function is eased to one fixed value along the part's
/// edge, so no stream can cross that edge, whatever the shape.
public enum Airflow {
    /// Warmth of air that has not touched anything.
    public static let ambient = 30.0
    /// Smallest distance between samples, in points. Fine enough to resolve the gaps between fins.
    public static let cell: CGFloat = 2
    /// Parts grow with the window, so a large one needs no more samples than this to stay just as sharp.
    static let mostSamples: CGFloat = 120_000
    /// How fast warm air drifts up when no fan is running, in points per second.
    public static let risingPace = 14.0

    /// Share of the intake that stays open at the fan's lowest speed.
    public static func gap(forSpeed fraction: Double) -> Double {
        0.16 + 0.84 * max(0, min(1, fraction))
    }

    /// The speed for a given intake gap; the inverse of `gap(forSpeed:)`.
    public static func speed(forGap gap: Double) -> Double {
        max(0, min(1, (gap - 0.16) / 0.84))
    }

    /// How fast air is shown moving, in points of the window per second. Each step up in fan speed multiplies the
    /// pace, so a change is as easy to see at low speeds as at high ones.
    public static func pace(forSpeed fraction: Double) -> Double {
        40 * pow(11, max(0, min(1, fraction)))
    }

    /// Air pushed in from the left. Each fan has an intake and an equal share of the height.
    public static func driven(size: CGSize, speeds: [Double], parts: [AirflowPart]) -> AirField {
        let height = size.height / CGFloat(max(1, speeds.count))
        let spread = min(260, size.width * 0.36)
        let fields = speeds.enumerated().map { index, speed in
            let middle = height * (CGFloat(index) + 0.5)
            let near = height / 2 * gap(forSpeed: speed)
            // A fast fan overfills the tunnel; a slow one makes a narrower stream.
            let far = max(near, height / 2 * (0.80 + 0.32 * speed))
            return Field(parts: parts) { point in
                let t = max(0, min(1, point.x / spread))
                return (point.y - middle) / (near + (far - near) * t * t * (3 - 2 * t))
            }
        }
        return sample(size: size, fields: fields, isRising: false)
    }

    /// Still air: with the fan off, warmth rises from the parts.
    public static func rising(size: CGSize, parts: [AirflowPart]) -> AirField {
        let half = size.width / 2
        return sample(size: size, fields: [Field(parts: parts) { ($0.x - half) / half }], isRising: true)
    }

    /// Walks downstream one slice at a time, handing the warmth of each stream on to the next slice.
    private static func sample(size: CGSize, fields: [Field], isRising: Bool) -> AirField {
        let cell = max(cell, (size.width * size.height / mostSamples).squareRoot())
        let columns = max(2, Int((size.width / cell).rounded(.up)))
        let rows = max(2, Int((size.height / cell).rounded(.up)))
        let stepX = size.width / CGFloat(columns), stepY = size.height / CGFloat(rows)
        let slices = isRising ? rows : columns
        let across = isRising ? columns : rows
        let bins = 160
        var samples = [SIMD4<Float>](repeating: .zero, count: columns * rows)
        var carried = [[Double]](repeating: [Double](repeating: ambient, count: bins), count: fields.count)
        var sum = [Double](repeating: 0, count: bins * fields.count)
        var hits = [Int](repeating: 0, count: bins * fields.count)

        for slice in 0..<slices {
            for index in sum.indices { sum[index] = 0; hits[index] = 0 }
            for place in 0..<across {
                let column = isRising ? place : slice
                let row = isRising ? rows - 1 - slice : place
                let point = CGPoint(x: (CGFloat(column) + 0.5) * stepX, y: (CGFloat(row) + 0.5) * stepY)

                var fan = 0
                var stream = fields.isEmpty ? 2 : fields[0].value(at: point)
                for other in fields.indices.dropFirst() {
                    let value = fields[other].value(at: point)
                    if abs(value) < abs(stream) { stream = value; fan = other }
                }
                guard !fields.isEmpty else { continue }

                var open = 1.0
                var gained = 0.0
                let position = max(0, min(Double(bins - 1), (Double(stream) + 1.2) / 2.4 * Double(bins - 1)))
                let low = min(bins - 2, Int(position))
                let part = position - Double(low)
                var warmth = carried[fan][low] * (1 - part) + carried[fan][low + 1] * part
                for body in fields[fan].solids {
                    let distance = Double(body.part.distance(to: point))
                    open = min(open, max(0, min(1, distance / 3)))
                    guard let celsius = body.part.celsius, celsius > warmth, distance > 0, distance < 62 else { continue }
                    let closeness = 1 - distance / 62
                    gained += (celsius + 8 - warmth) * 0.055 * closeness * closeness
                }
                warmth += gained
                warmth -= (warmth - ambient) * 0.0012
                if open > 0 {
                    let bin = fan * bins + Int(position.rounded())
                    sum[bin] += warmth
                    hits[bin] += 1
                }
                if !isRising {
                    // Soft edges to the stream.
                    let edge = max(0, min(1, (1.02 - Double(abs(stream))) / 0.22))
                    open *= edge * edge * (3 - 2 * edge)
                }
                samples[row * columns + column] = SIMD4(Float(stream), Float(warmth), Float(open), Float(fan))
            }
            for fan in fields.indices {
                // Streams squeezed too thin to be sampled here take the warmth of their neighbours.
                var previous: Int?
                for bin in 0..<bins where hits[fan * bins + bin] > 0 {
                    let value = sum[fan * bins + bin] / Double(hits[fan * bins + bin])
                    if let previous, bin - previous > 1 {
                        let start = carried[fan][previous]
                        for gap in (previous + 1)..<bin {
                            carried[fan][gap] = start + (value - start) * Double(gap - previous) / Double(bin - previous)
                        }
                    }
                    carried[fan][bin] = value
                    previous = bin
                }
            }
        }
        return AirField(columns: columns, rows: rows, samples: samples)
    }

    /// The stream function with every part standing in it.
    private struct Field {
        struct Body {
            let part: AirflowPart
            /// How far from the edge the part still pushes air aside.
            let range: CGFloat
            let value: CGFloat
        }

        let base: (CGPoint) -> CGFloat
        var solids: [Body] = []
        var fins: [Body] = []

        init(parts: [AirflowPart], base: @escaping (CGPoint) -> CGFloat) {
            self.base = base
            solids = parts.filter { !$0.isFin }.map {
                Body(part: $0, range: 0.75 * min($0.size.width, $0.size.height), value: base($0.divide))
            }
            // Plates line up with the air that has already made way for the larger parts.
            fins = parts.filter(\.isFin).map {
                Body(part: $0, range: 5, value: Self.ease(base($0.center), at: $0.center, around: solids))
            }
        }

        func value(at point: CGPoint) -> CGFloat {
            Self.ease(Self.ease(base(point), at: point, around: solids), at: point, around: fins)
        }

        private static func ease(_ value: CGFloat, at point: CGPoint, around bodies: [Body]) -> CGFloat {
            var free: CGFloat = 1
            var pull: CGFloat = 0
            var weight: CGFloat = 0
            for body in bodies {
                let part = body.part
                let margin = body.range + 4
                guard abs(point.x - part.center.x) < part.size.width / 2 + margin,
                      abs(point.y - part.center.y) < part.size.height / 2 + margin else { continue }
                let near = 1 - max(0, min(1, (part.distance(to: point) - (part.isFin ? 1 : 3)) / body.range))
                let held = near * near * near
                // Weights chosen so that at any part's edge only that part counts.
                pull = pull * (1 - held) + body.value * held * free
                weight = weight * (1 - held) + held * free
                free *= 1 - held
            }
            let total = free + weight
            return total > 1e-9 ? (value * free + pull) / total : value
        }
    }
}
