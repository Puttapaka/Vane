// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import XCTest
@testable import VaneCore

final class AirflowTests: XCTestCase {
    private let parts = [
        AirflowPart(center: CGPoint(x: 280, y: 170), size: CGSize(width: 104, height: 104), corner: 6, celsius: 80),
        AirflowPart(center: CGPoint(x: 475, y: 250), size: CGSize(width: 90, height: 80), corner: 6, celsius: 60),
        AirflowPart(center: CGPoint(x: 680, y: 85), size: CGSize(width: 130, height: 62), corner: 10, celsius: 32),
        AirflowPart(center: CGPoint(x: 680, y: 165), size: CGSize(width: 130, height: 72), corner: 10, celsius: 32),
        AirflowPart(center: CGPoint(x: 280, y: 100), size: CGSize(width: 104, height: 3), corner: 1, celsius: nil, isFin: true),
        AirflowPart(center: CGPoint(x: 280, y: 88), size: CGSize(width: 104, height: 3), corner: 1, celsius: nil, isFin: true)
    ]

    func testIntakeGapAndSpeedAreInverse() {
        for speed in stride(from: 0.0, through: 1.0, by: 0.1) {
            XCTAssertEqual(Airflow.speed(forGap: Airflow.gap(forSpeed: speed)), speed, accuracy: 1e-9)
        }
        XCTAssertEqual(Airflow.speed(forGap: 0), 0)
        XCTAssertEqual(Airflow.speed(forGap: 2), 1)
    }

    private let size = CGSize(width: 820, height: 340)

    private func field(_ speeds: [Double] = [0.6]) -> AirField {
        Airflow.driven(size: size, speeds: speeds, parts: parts)
    }

    private func column(_ x: CGFloat, of field: AirField) -> [SIMD4<Float>] {
        let column = Int(x / size.width * CGFloat(field.columns))
        return (0..<field.rows).map { field[column, $0] }
    }

    func testNoAirInsideParts() {
        let field = field()
        for row in 0..<field.rows {
            for column in 0..<field.columns {
                let point = CGPoint(x: (CGFloat(column) + 0.5) * 2, y: (CGFloat(row) + 0.5) * 2)
                for part in parts where !part.isFin && part.distance(to: point) < 0 {
                    XCTAssertEqual(field[column, row].z, 0)
                }
            }
        }
    }

    /// Along a part's edge the stream number must not change, or air would be crossing the edge.
    func testAirNeverCrossesAnEdge() {
        let field = field()
        for part in parts where !part.isFin {
            var edge: [Float] = []
            for row in 0..<field.rows {
                for column in 0..<field.columns {
                    let point = CGPoint(x: (CGFloat(column) + 0.5) * 2, y: (CGFloat(row) + 0.5) * 2)
                    if abs(part.distance(to: point)) < 2.5 { edge.append(field[column, row].x) }
                }
            }
            XCTAssertGreaterThan(edge.count, 50)
            XCTAssertLessThan(edge.max()! - edge.min()!, 0.02)
        }
    }

    func testAirReachesTheEndAndWarmsOnlyPastHotParts() {
        for speed in [0, 0.4, 1] {
            let air = field([speed])
            XCTAssertGreaterThan(column(818, of: air).map(\.z).max()!, 0.9)
            XCTAssertEqual(Double(column(1, of: air).map(\.y).max()!), Airflow.ambient, accuracy: 0.5)
            XCTAssertGreaterThan(column(400, of: air).map(\.y).max()!, 55)
        }
        let empty = Airflow.driven(size: size, speeds: [0.5], parts: [])
        XCTAssertEqual(Double(empty.samples.map(\.y).max()!), Airflow.ambient, accuracy: 0.01)
    }

    func testAirPassesBetweenFinsAndBetweenBatteryCells() {
        let air = field()
        func flow(x: CGFloat, _ range: ClosedRange<CGFloat>) -> Float {
            let streams = (0..<air.rows).filter { range.contains((CGFloat($0) + 0.5) * 2) }.map { air[Int(x / 2), $0].x }
            return streams.max()! - streams.min()!
        }
        XCTAssertGreaterThan(flow(x: 280, 88...100), 0.01)
        XCTAssertGreaterThan(flow(x: 680, 116...129), 0.05)
    }

    func testEachFanMovesItsOwnHalf() {
        let start = column(1, of: field([0.5, 0.5]))
        XCTAssertEqual(start[start.count / 4].w, 0)
        XCTAssertEqual(start[start.count * 3 / 4].w, 1)
    }

    func testStillAirRisesWarmAboveHotParts() {
        let air = Airflow.rising(size: size, parts: parts.filter { !$0.isFin })
        XCTAssertGreaterThan(air[140, 2].y, 45, "Above the hot part")
        XCTAssertEqual(Double(air[140, air.rows - 1].y), Airflow.ambient, accuracy: 6)
        XCTAssertLessThan(air[8, 2].y, 32, "Away from every part")
    }

    func testAirMovesFasterWithTheFan() {
        let paces = stride(from: 0.0, through: 1.0, by: 0.1).map(Airflow.pace(forSpeed:))
        XCTAssertTrue(zip(paces, paces.dropFirst()).allSatisfy { $1 > $0 * 1.2 })
        XCTAssertGreaterThan(paces.last! / paces[0], 10)
    }

    func testAHugeWindowIsNoSlowerThanALargeOne() {
        let air = Airflow.driven(size: CGSize(width: 3400, height: 1500), speeds: [0.6], parts: parts)
        XCTAssertLessThan(air.columns * air.rows, 130_000)
    }

    func testSamplingIsFastEnoughToAnimate() {
        let start = Date()
        for _ in 0..<5 { _ = Airflow.driven(size: CGSize(width: 1400, height: 480), speeds: [0.6], parts: parts) }
        print("airflow: \(Date().timeIntervalSince(start) / 5 * 1000) ms per field")
    }
}
