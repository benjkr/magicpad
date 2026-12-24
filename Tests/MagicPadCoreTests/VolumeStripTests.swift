import XCTest
@testable import MagicPadCore

final class VolumeStripTests: XCTestCase {
    private var strip = VolumeStrip()
    private var volume = 0.5
    private var time = 0.0

    override func setUp() {
        strip = VolumeStrip()
        volume = 0.5
    }

    @discardableResult
    private func frame(_ touches: [Touch], held: Bool = true, after: Double = 0.01) -> VolumeStrip.Event? {
        time += after
        let event = strip.update(touches: touches, triggerHeld: held, time: time, volume: { volume })
        if case .changed(let level) = event { volume = level }
        return event
    }

    private func finger(_ x: Double, y: Double = 0.9, id: Int32 = 1) -> Touch {
        Touch(id: id, x: x, y: y)
    }

    private func slide(from start: Double, to end: Double, steps: Int = 100) {
        for step in 0...steps {
            frame([finger(start + (end - start) * Double(step) / Double(steps))])
        }
    }

    func testSlidingRightRaisesAndLeftLowers() {
        slide(from: 0.4, to: 0.6)
        XCTAssertGreaterThan(volume, 0.65)
        frame([])
        slide(from: 0.6, to: 0.3)
        XCTAssertLessThan(volume, 0.45)
    }

    func testFullWidthCoversTheWholeRange() {
        slide(from: 0.95, to: 0.02)
        XCTAssertEqual(volume, 0)
        frame([])
        slide(from: 0.02, to: 0.98)
        XCTAssertEqual(volume, 1)
    }

    func testDoesNothingWithoutTheKey() {
        XCTAssertNil(frame([finger(0.2)], held: false))
        XCTAssertNil(frame([finger(0.8)], held: false))
        XCTAssertFalse(strip.isActive)
    }

    func testDoesNothingBelowTheStrip() {
        XCTAssertNil(frame([finger(0.2, y: 0.5)]))
        XCTAssertNil(frame([finger(0.8, y: 0.5)]))
        XCTAssertFalse(strip.isActive)
    }

    func testTwoFingersInTheStripDoNotStartASlide() {
        XCTAssertNil(frame([finger(0.3), finger(0.6, id: 2)]))
        XCTAssertFalse(strip.isActive)
    }

    func testTouchingAndRestingChangesNothing() {
        XCTAssertEqual(frame([finger(0.9)]), .began)
        XCTAssertNil(frame([finger(0.905)]))
        XCTAssertNil(frame([finger(0.897)]))
        XCTAssertEqual(volume, 0.5)
    }

    func testTheVolumeMovesInTheSameFrameTheSlideStarts() {
        frame([finger(0.4)])
        frame([finger(0.46)])
        XCTAssertEqual(volume, 0.5 + (0.06 - VolumeStrip.deadZone) / 0.9, accuracy: 0.001)
        frame([])
        volume = 0.5
        strip.jumpsToFinger = true
        frame([finger(0.4)])
        frame([finger(0.32)])
        XCTAssertEqual(volume, 0.3, accuracy: 0.001)
    }

    func testDriftingOutOfTheStripKeepsSliding() {
        frame([finger(0.4)])
        frame([finger(0.42, y: 0.7)])
        XCTAssertNotNil(frame([finger(0.5, y: 0.5)]))
        XCTAssertGreaterThan(volume, 0.5)
    }

    func testAPalmElsewhereIsIgnored() {
        let palm = finger(0.1, y: 0.2, id: 9)
        XCTAssertEqual(frame([palm, finger(0.4)]), .began)
        frame([palm, finger(0.42)])
        XCTAssertNotNil(frame([palm, finger(0.5)]))
    }

    func testReversingAtFullVolumeRespondsImmediately() {
        slide(from: 0.2, to: 0.9)
        XCTAssertEqual(volume, 1)
        frame([finger(0.85)])
        XCTAssertLessThan(volume, 0.96)
    }

    func testReportsTheSlidingFingerAndLevel() {
        XCTAssertNil(strip.touchID)
        frame([finger(0.1, y: 0.2, id: 9), finger(0.4, id: 3)])
        XCTAssertEqual(strip.touchID, 3)
        XCTAssertEqual(strip.level, 0.5)
        frame([])
        XCTAssertNil(strip.touchID)
        XCTAssertNil(strip.level)
    }

    func testLiftingAfterASlideIsNotATap() {
        frame([finger(0.4)])
        frame([finger(0.5)])
        XCTAssertEqual(frame([]), .ended(wasTap: false))
        XCTAssertFalse(strip.isActive)
    }

    func testABriefTouchIsATap() {
        frame([finger(0.5)])
        frame([finger(0.504)], after: 0.1)
        XCTAssertEqual(frame([], after: 0.05), .ended(wasTap: true))
        XCTAssertEqual(volume, 0.5)
    }

    func testALongTouchOrReleasingTheKeyIsNotATap() {
        frame([finger(0.5)])
        XCTAssertEqual(frame([], after: 0.5), .ended(wasTap: false))
        frame([finger(0.5)])
        XCTAssertEqual(frame([finger(0.5)], held: false), .ended(wasTap: false))
        frame([finger(0.5)])
        XCTAssertEqual(strip.cancel(), .ended(wasTap: false))
    }

    func testJumpModeLeavesTheVolumeAloneForATap() {
        strip.jumpsToFinger = true
        frame([finger(0.9)])
        frame([finger(0.9)], after: 0.1)
        XCTAssertEqual(frame([]), .ended(wasTap: true))
        XCTAssertEqual(volume, 0.5)
    }

    func testJumpModeFollowsFingerPosition() {
        strip.jumpsToFinger = true
        XCTAssertEqual(frame([finger(0.95)]), .began)
        frame([finger(0.95)], after: 0.4)
        frame([finger(0.95)])
        XCTAssertEqual(volume, 1, accuracy: 0.001)
        frame([finger(0.5)])
        XCTAssertEqual(volume, 0.5, accuracy: 0.001)
        frame([finger(0.01)])
        XCTAssertEqual(volume, 0)
    }
}
