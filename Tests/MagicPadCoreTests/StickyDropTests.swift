import XCTest
@testable import MagicPadCore

final class StickyDropTests: XCTestCase {
    private let size = 74.0
    private var drop = StickyDrop(size: 74)

    private func hold(_ thing: Int, pull: Double = 0, y: Double = 0) -> StickyDrop.Hold {
        .init(thing: thing, place: .init(x: Double(thing % 10) * size, y: y), pull: .init(x: pull, y: 0), isPulled: true)
    }
    private func box(_ point: StickyDrop.Point) -> LiquidBox { LiquidBox(x: point.x, y: point.y, width: size, height: size, radius: 21) }
    func testAtRestItIsExactlyItsBox() {
        drop.step(by: 0, hold(0))
        XCTAssertEqual(drop.shape(box), box(.init(x: 0, y: 0)))
        XCTAssertFalse(drop.isMoving)
    }

    func testItGoesRightAwayAndGetsOnlyALittleLonger() {
        drop.step(by: 0, hold(0))
        var farthest = 0.0, longest = 0.0
        for picture in 1...45 {
            drop.step(by: 1.0 / 60, hold(1))
            XCTAssertGreaterThan(drop.tail.x, 0)
            if picture == 5 { XCTAssertGreaterThan(drop.body.x, size * 0.6) }
            if picture == 9 { XCTAssertGreaterThan(drop.tail.x, size * 0.6) }
            farthest = max(farthest, drop.body.x, drop.tail.x)
            longest = max(longest, drop.body.x - drop.tail.x)
        }
        // It gets a little longer on its way, hardly swings past, and then everything is in one place.
        XCTAssertGreaterThan(longest, size * 0.1)
        XCTAssertLessThan(longest, size * 0.46)
        XCTAssertLessThan(farthest, size * 1.03)
        XCTAssertFalse(drop.isMoving)
        XCTAssertEqual(drop.tail.x, size, accuracy: 0.2)
    }

    func testAPullMakesItLongerTowardTheFinger() {
        drop.step(by: 0, hold(0))
        drop.step(by: 1.0 / 60, hold(0, pull: size * 0.45))
        let shape = drop.shape(box)
        XCTAssertGreaterThan(shape.x + shape.halfWidth, size * 0.6)
        XCTAssertEqual(shape.x - shape.halfWidth, -size / 2, accuracy: 0.01)
        XCTAssertEqual(shape.halfHeight, size / 2, accuracy: 0.01)
    }

    func testNothingJumps() {
        drop.step(by: 0, hold(0))
        // The pull changes its side when the drop goes to the next one.
        drop.step(by: 0.5, hold(0, pull: 33))
        let before = (drop.body.x, drop.tail.x)
        drop.step(by: 0, hold(1, pull: -30))
        XCTAssertEqual(drop.body.x, before.0, accuracy: 0.001)
        XCTAssertEqual(drop.tail.x, before.1, accuracy: 0.001)
    }

    func testAQuickFingerDoesNotLeaveTheTailFarBehind() {
        drop.step(by: 0, hold(0))
        for thing in 1...8 {
            for _ in 0..<2 { drop.step(by: 1.0 / 60, hold(thing)) }
            XCTAssertLessThan(drop.body.x - drop.tail.x, size * 0.5)
        }
        for _ in 0..<60 { drop.step(by: 1.0 / 60, hold(8)) }
        XCTAssertEqual(drop.tail.x, 8 * size, accuracy: 0.2)
    }

    func testUpToAnotherRowItRisesBeforeItGoesToTheSide() {
        drop.step(by: 0, hold(0))
        for _ in 0..<5 { drop.step(by: 1.0 / 60, hold(12, y: 110), isLevel: false) }
        XCTAssertGreaterThan(drop.body.y / 110, drop.body.x / (2 * size))
        for _ in 0..<70 { drop.step(by: 1.0 / 60, hold(12, y: 110), isLevel: false) }
        XCTAssertFalse(drop.isMoving)
        XCTAssertEqual(drop.body.y, 110, accuracy: 0.2)
    }
}
