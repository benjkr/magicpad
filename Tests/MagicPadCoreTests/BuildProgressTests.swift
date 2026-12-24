import XCTest
@testable import MagicPadCore

final class BuildProgressTests: XCTestCase {
    private let start = "[2/5] Write swift-version.txt\n"
    private let core = "[2/5] Write swift-version.txt\n[4/6] Compiling MagicPadCore Version.swift\n"

    func testStepsMoveItForward() {
        var progress = BuildProgress(time: 100)
        progress.update(log: start, time: 100)
        XCTAssertEqual(progress.fraction, 0)
        progress.update(log: core, time: 110)
        XCTAssertEqual(progress.fraction, 0.3, accuracy: 0.001)
        progress.update(log: core + "[6/7] Compiling MagicPad main.swift\n", time: 130)
        XCTAssertEqual(progress.fraction, 0.9, accuracy: 0.001)
        XCTAssertFalse(progress.isBuilt)
        progress.update(log: core + "Built /tmp/build/MagicPad.app\n", time: 131)
        XCTAssertEqual(progress.fraction, 1)
        XCTAssertTrue(progress.isBuilt)
    }

    func testKeepsMovingDuringAStepWithoutFinishingIt() {
        var progress = BuildProgress(time: 0)
        var last = -1.0
        for time in stride(from: 1.0, through: 60, by: 1) {
            progress.update(log: start, time: time)
            XCTAssertGreaterThan(progress.fraction, last)
            XCTAssertLessThan(progress.fraction, 0.3)
            last = progress.fraction
        }
    }
}
