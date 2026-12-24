import XCTest
@testable import MagicPadCore

final class SongStripTests: XCTestCase {
    private var strip = SongStrip()

    override func setUp() { strip = SongStrip() }

    @discardableResult
    private func frame(_ touches: [Touch], held: Bool = true) -> SongStrip.Event? {
        strip.update(touches: touches, triggerHeld: held)
    }

    private func finger(_ x: Double, y: Double = 0.6, id: Int32 = 1) -> Touch { Touch(id: id, x: x, y: y) }

    /// What a swipe skips to, in order.
    private func swipe(from start: Double, to end: Double, y: Double = 0.6, endY: Double? = nil) -> [Skip] {
        var skips: [Skip] = []
        for step in 0...50 {
            let part = Double(step) / 50
            let touch = finger(start + (end - start) * part, y: y + ((endY ?? y) - y) * part)
            if case .skipped(let skip) = frame([touch]) { skips.append(skip) }
        }
        return skips
    }

    func testLeftToRightIsNextAndRightToLeftIsPrevious() {
        XCTAssertEqual(swipe(from: 0.3, to: 0.6), [.next])
        frame([])
        XCTAssertEqual(swipe(from: 0.6, to: 0.3), [.previous])
    }

    func testOneSwipeSkipsOnceUntilTheFingerLifts() {
        XCTAssertEqual(swipe(from: 0.02, to: 0.98), [.next])
        XCTAssertEqual(swipe(from: 0.98, to: 0.02), [])
        XCTAssertEqual(strip.skip, .next)
        XCTAssertEqual(frame([]), .ended)
        XCTAssertNil(strip.skip)
        XCTAssertEqual(swipe(from: 0.98, to: 0.5), [.previous])
    }

    func testRestingAndShortMovementsDoNothing() {
        XCTAssertEqual(frame([finger(0.5)]), .began)
        XCTAssertNil(frame([finger(0.55)]))
        XCTAssertNil(frame([finger(0.45)]))
        XCTAssertEqual(frame([]), .ended)
    }

    func testMovingUpOrDownDoesNothing() {
        XCTAssertEqual(swipe(from: 0.4, to: 0.55, y: 0.7, endY: 0.3), [])
    }

    func testDoesNothingWithoutTheKeyOrOutsideTheArea() {
        XCTAssertNil(frame([finger(0.2)], held: false))
        XCTAssertNil(frame([finger(0.2, y: 0.2)]))
        XCTAssertNil(frame([finger(0.2), finger(0.6, id: 2)]))
        XCTAssertFalse(strip.isActive)
    }

    func testReleasingTheKeyEndsTheSwipe() {
        frame([finger(0.3)])
        XCTAssertEqual(frame([finger(0.6)], held: false), .ended)
        XCTAssertNil(strip.cancel())
    }

    func testLeavingTheAreaKeepsSwiping() {
        frame([finger(0.3, y: 0.52)])
        XCTAssertEqual(frame([finger(0.45, y: 0.45)]), .skipped(.next))
    }
}
