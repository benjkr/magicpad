import XCTest
@testable import MagicPadCore

final class ListGestureTests: XCTestCase {
    private var gesture = ListGesture(area: PadArea(left: 0.3, right: 0.7, bottom: 0.4, top: 0.9))
    private var count = 40.0, time = 0.0, x = 0.5, y = 0.8

    override func setUp() {
        gesture = ListGesture(area: PadArea(left: 0.3, right: 0.7, bottom: 0.4, top: 0.9))
        (count, time, x, y) = (40, 0, 0.5, 0.8)
    }

    @discardableResult
    private func frame() -> GestureEvent? {
        time += 0.01
        return gesture.update(touches: [Touch(id: 1, x: x, y: y)], triggerHeld: true, time: time) { count }
    }
    private func lift() -> GestureEvent? { gesture.update(touches: [], triggerHeld: true, time: time) { count } }
    /// Of the key.
    private func letGo() -> GestureEvent? { gesture.update(touches: [], triggerHeld: false, time: time) { count } }
    private func rest(_ seconds: Double) { for _ in 0..<Int(seconds * 100) { frame() } }
    /// In tiny steps, like a real finger.
    private func slide(x newX: Double? = nil, y newY: Double? = nil) {
        let start = (x, y)
        for step in 1...100 {
            x = start.0 + ((newX ?? start.0) - start.0) * Double(step) / 100
            y = start.1 + ((newY ?? start.1) - start.1) * Double(step) / 100
            frame()
        }
    }

    func testGoesDownAndBackUp() {
        XCTAssertEqual(frame(), .began)
        XCTAssertNil(gesture.place)
        slide(y: 0.5)
        XCTAssertEqual(gesture.place?.index, 4)
        slide(y: 0.8)
        XCTAssertEqual(gesture.place?.index, 0)
        XCTAssertEqual(lift(), .lifted(wasTap: false))
        XCTAssertNil(gesture.touchID)
        XCTAssertNil(letGo())
        XCTAssertNil(gesture.place)
    }

    func testChoosesWhenTheKeyIsLetGoAndNotBefore() {
        frame()
        slide(y: 0.5)
        XCTAssertEqual(lift(), .lifted(wasTap: false))
        XCTAssertTrue(gesture.isOpen)
        XCTAssertEqual(gesture.place, ListPlace(index: 4, count: 40, position: 4))
        XCTAssertEqual(letGo(), .finished(.choose(4)))
        XCTAssertFalse(gesture.isOpen)
        XCTAssertNil(letGo())
    }

    func testTheNextFingerGoesOnFromThereWhereverItComesDown() {
        frame()
        slide(y: 0.5)
        _ = lift()
        (x, y) = (0.1, 0.35)
        XCTAssertEqual(frame(), .began)
        XCTAssertEqual(gesture.place?.index, 4)
        slide(y: 0.35 - 2 * 0.07)
        XCTAssertEqual(gesture.place?.index, 6)
        slide(y: 0.35)
        XCTAssertEqual(gesture.place?.index, 4)
        _ = lift()
        XCTAssertEqual(letGo(), .finished(.choose(4)))
    }

    func testTheKeyCanAlsoBeLetGoWithTheFingerThere() {
        frame()
        slide(y: 0.66)
        XCTAssertEqual(gesture.update(touches: [Touch(id: 1, x: x, y: y)], triggerHeld: false, time: time) { count }, .finished(.choose(2)))
    }

    func testAFingerThatOnlyRestsDoesNothing() {
        frame()
        rest(2)
        XCTAssertNil(gesture.place)
        XCTAssertTrue(gesture.canBeInterrupted)
        XCTAssertEqual(lift(), .lifted(wasTap: false))
        XCTAssertFalse(gesture.isOpen)
    }

    func testRollsOnAtTheEdgeAndBack() {
        frame()
        slide(y: 0.03)
        let before = gesture.place?.index ?? 0
        rest(1)
        let after = gesture.place?.index ?? 0
        XCTAssertGreaterThan(after, before + 5)
        // It gets faster, and stops at the last one.
        rest(1)
        XCTAssertGreaterThan((gesture.place?.index ?? 0) - after, after - before)
        rest(5)
        XCTAssertEqual(gesture.place?.index, 39)
        // Turning around works at once.
        slide(y: 0.15)
        XCTAssertLessThan(gesture.place?.index ?? 39, 39)
        slide(y: 0.97)
        rest(6)
        XCTAssertEqual(gesture.place?.index, 0)
    }

    func testAFingerThatComesDownAtTheEdgeDoesNotRollAway() {
        gesture = ListGesture(area: PadArea(left: 0, right: 1, bottom: 0, top: 1))
        y = 0.1
        frame()
        y = 0.075
        rest(2)
        XCTAssertLessThanOrEqual(gesture.place?.index ?? 0, 1)
        _ = letGo()
        y = 0.95
        frame()
        slide(y: 0.84)
        rest(1)
        XCTAssertEqual(gesture.place?.index, 2)
    }

    func testTakesOutToTheRightAndMoves() {
        frame()
        slide(y: 0.45)
        slide(x: 0.62)
        XCTAssertEqual(gesture.place?.hold, .moving(from: 5))
        XCTAssertEqual(gesture.place?.index, 5)
        slide(y: 0.6)
        XCTAssertEqual(gesture.place?.index, 3)
        // Never in front of what is playing.
        slide(y: 0.9)
        XCTAssertEqual(gesture.place?.index, 1)
        XCTAssertEqual(lift(), .finished(.move(from: 5, to: 1)))
        // It isn't chosen, so letting go doesn't play it.
        XCTAssertEqual(gesture.place, ListPlace(index: 1, count: 40, position: 1, hold: .done))
        XCTAssertNil(letGo())
    }

    func testAfterMovingOneItGoesOn() {
        frame()
        slide(y: 0.45)
        slide(x: 0.62)
        slide(y: 0.6)
        _ = lift()
        (x, y) = (0.5, 0.8)
        frame()
        XCTAssertEqual(gesture.place?.hold, .done)
        slide(y: 0.66)
        XCTAssertEqual(gesture.place, ListPlace(index: 5, count: 40, position: gesture.place?.position ?? 0))
        XCTAssertEqual(letGo(), .finished(.choose(5)))
    }

    func testPutBackWhereItWasNothingHappens() {
        frame()
        slide(y: 0.5)
        slide(x: 0.62)
        XCTAssertEqual(lift(), .lifted(wasTap: false))
    }

    func testThrowsAwayToTheLeft() {
        frame()
        slide(y: 0.5)
        slide(x: 0.38)
        XCTAssertEqual(gesture.place?.hold, .removing(1))
        // Up and down doesn't matter meanwhile.
        slide(y: 0.4)
        XCTAssertEqual(gesture.place?.index, 4)
        XCTAssertEqual(lift(), .finished(.remove(4)))
        XCTAssertEqual(gesture.place, ListPlace(index: 4, count: 39, position: 4, hold: .done))
        XCTAssertNil(letGo())
    }

    func testThrowsAwayTheLastOne() {
        count = 3
        frame()
        slide(y: 0.5)
        slide(x: 0.38)
        XCTAssertEqual(lift(), .finished(.remove(2)))
        XCTAssertEqual(gesture.place?.index, 1)
        (x, y) = (0.5, 0.8)
        frame()
        slide(x: 0.3)
        XCTAssertEqual(lift(), .finished(.remove(1)))
        XCTAssertEqual(gesture.place, ListPlace(index: 0, count: 1, position: 0, hold: .done))
        (x, y) = (0.5, 0.8)
        frame()
        slide(y: 0.5)
        XCTAssertEqual(gesture.place?.index, 0)
        XCTAssertNil(letGo())
    }

    func testCanChangeItsMindAboutThrowingAway() {
        frame()
        slide(y: 0.5)
        slide(x: 0.43)
        guard case .removing = gesture.place?.hold else { return XCTFail() }
        XCTAssertEqual(lift(), .lifted(wasTap: false))
        XCTAssertNil(letGo())
        (x, y) = (0.5, 0.8)
        frame()
        slide(y: 0.5)
        slide(x: 0.38)
        slide(x: 0.5)
        XCTAssertEqual(gesture.place?.hold, .nothing)
        XCTAssertEqual(letGo(), .finished(.choose(4)))
    }

    func testASlantedSlideIsStillASlide() {
        frame()
        slide(x: 0.62, y: 0.4)
        XCTAssertEqual(gesture.place?.hold, .nothing)
        slide(x: 0.4, y: 0.75)
        XCTAssertEqual(gesture.place?.index, 1)
        XCTAssertEqual(letGo(), .finished(.choose(1)))
    }

    func testTheSongThatPlaysStaysWhereItIs() {
        frame()
        slide(x: 0.3)
        XCTAssertEqual(gesture.place?.hold, .nothing)
        slide(x: 0.7)
        XCTAssertEqual(gesture.place?.hold, .nothing)
        XCTAssertEqual(lift(), .lifted(wasTap: false))
    }

    func testCatchesUpWhenTheListIsKnownLater() {
        count = 0
        frame()
        slide(y: 0.5)
        XCTAssertNil(gesture.place)
        count = 40
        frame()
        XCTAssertEqual(gesture.place?.index, 4)
        // While the finger moves, it stays the same list.
        count = 3
        slide(y: 0.4)
        XCTAssertEqual(gesture.place?.count, 40)
    }

    func testOnTheBoard() {
        var board = ControlBoard([Control(.queue, area: PadArea(left: 0, right: 1, bottom: 0.4, top: 0.7))])
        // It is wider than it is high, and still goes up and down.
        XCTAssertEqual(board.controls[0].axis, .upright)
        XCTAssertNil(board.controls[0].turned(around: []))
        XCTAssertEqual(Control.load(Control.save(board.controls)), board.controls)
        func update(_ touches: [Touch], _ time: Double, held: Bool = true) -> ControlBoard.Event? {
            board.update(touches: touches, triggerHeld: held, time: time) { _ in 0 } count: { 10 }
        }
        XCTAssertEqual(update([Touch(id: 1, x: 0.5, y: 0.6)], 0), .init(.queue, .began))
        for step in 1...20 { XCTAssertNil(update([Touch(id: 1, x: 0.5, y: 0.6 - Double(step) / 100)], Double(step) / 100)) }
        XCTAssertEqual(board.listPlace?.index, 3)
        XCTAssertEqual(update([], 1), .init(.queue, .lifted(wasTap: false)))
        XCTAssertEqual(board.listPlace?.index, 3)
        // Beside it, too.
        XCTAssertEqual(update([Touch(id: 2, x: 0.5, y: 0.9)], 2), .init(.queue, .began))
        XCTAssertEqual(board.listPlace?.index, 3)
        XCTAssertEqual(update([], 3), .init(.queue, .lifted(wasTap: false)))
        XCTAssertEqual(update([], 4, held: false), .init(.queue, .finished(.choose(3))))
        XCTAssertNil(board.kind)
        // A finger that only rests leaves nothing open.
        _ = update([Touch(id: 3, x: 0.5, y: 0.6)], 5)
        XCTAssertEqual(update([], 6), .init(.queue, .ended))
        XCTAssertNil(board.kind)
    }
}
