// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import XCTest
@testable import VaneCore

final class AirflowTests: XCTestCase {
    func testStoppedFanMovesNothing() {
        let drive = Airflow.drive(rpm: 0, maxRPM: 6550)
        XCTAssertEqual(drive, 0)
        XCTAssertEqual(Airflow.turns(drive: drive), 0)
        XCTAssertEqual(Airflow.pace(drive: drive), 0)
        XCTAssertEqual(Airflow.reach(drive: drive), 0)
    }

    func testSlowestRunningFanStillLooksLikeItRuns() {
        let drive = Airflow.drive(rpm: 1200, maxRPM: 6550)
        XCTAssertGreaterThan(drive, 0.1)
        XCTAssertGreaterThan(Airflow.turns(drive: drive), 0.1)
    }

    func testFasterFanAlwaysLooksFaster() {
        let drives = stride(from: 2000.0, through: 6550, by: 350).map { Airflow.drive(rpm: $0, maxRPM: 6550) }
        for (slow, fast) in zip(drives, drives.dropFirst()) {
            XCTAssertLessThan(slow, fast)
            XCTAssertLessThan(Airflow.turns(drive: slow), Airflow.turns(drive: fast))
            XCTAssertLessThan(Airflow.pace(drive: slow), Airflow.pace(drive: fast))
            XCTAssertLessThan(Airflow.reach(drive: slow), Airflow.reach(drive: fast))
        }
        XCTAssertEqual(drives.last!, 1, accuracy: 0.001)
    }

    func testBrokenReadingsCountAsStopped() {
        XCTAssertEqual(Airflow.drive(rpm: .nan, maxRPM: 6550), 0)
        XCTAssertEqual(Airflow.drive(rpm: 3000, maxRPM: 0), 0)
        XCTAssertEqual(Airflow.drive(rpm: 9000, maxRPM: 6550), 1)
    }
}
