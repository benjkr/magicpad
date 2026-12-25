import XCTest
@testable import MagicPadCore

final class ChooseGestureTests: XCTestCase {
    private var gesture = ChooseGesture(area: .standardSongs)
    private var count = 10.0

    override func setUp() {
        gesture = ChooseGesture(area: .standardSongs)
        count = 10
    }

    @discardableResult
    private func frame(_ touches: [Touch], held: Bool = true) -> GestureEvent? {
        gesture.update(touches: touches, triggerHeld: held, time: 0) { count }
    }

    /// Moves a finger from one place to the next in tiny steps, and says what it chose and where.
    private func slide(_ stops: Double..., isUpright: Bool = false) -> [(index: Int, at: Double)] {
        var chosen: [(index: Int, at: Double)] = []
        var position = stops[0]
        func move() {
            let touch = isUpright ? Touch(id: 1, x: 0.5, y: position) : Touch(id: 1, x: position, y: 0.6)
            if case .chose(let choice) = frame([touch]) { chosen.append((choice.index, position)) }
        }
        move()
        for stop in stops.dropFirst() {
            let start = position
            for step in 1...400 {
                position = start + (stop - start) * Double(step) / 400
                move()
            }
        }
        return chosen
    }

    func testGoesThroughAllOfThemAndBack() {
        XCTAssertEqual(slide(0.05, 0.95, 0.05).map(\.index), Array(1...9) + (0...8).reversed())
        XCTAssertEqual(gesture.choice, Choice(index: 0, count: 10))
        XCTAssertEqual(frame([]), .ended(wasTap: false))
        XCTAssertNil(gesture.choice)
    }

    func testTellsExactlyWhereTheFingerIs() {
        count = 5
        frame([Touch(id: 1, x: 0.3, y: 0.6)])
        XCTAssertNil(gesture.reach)
        // Before it gets to the second one, and from the middle of the first one on.
        slide(0.3, 0.316)
        XCTAssertEqual(gesture.reach?.choice, Choice(index: 0, count: 5))
        XCTAssertNil(gesture.choice)
        XCTAssertTrue((0.5...1).contains(gesture.reach?.position ?? .nan))
        // It never jumps, and moves as evenly as the finger in between.
        var last = gesture.reach?.position ?? .nan
        for step in 1...400 {
            frame([Touch(id: 1, x: 0.316 + Double(step) / 400 * 0.6, y: 0.6)])
            let position = gesture.reach?.position ?? .nan
            XCTAssertGreaterThanOrEqual(position, last)
            XCTAssertLessThan(position - last, 0.05)
            last = position
        }
        // It ends in the middle of the last one, and the way beyond that is reported.
        XCTAssertEqual(last, 4.5, accuracy: 0.0001)
        XCTAssertGreaterThan(gesture.reach?.past ?? .nan, 0)
        frame([])
        XCTAssertNil(gesture.reach)
    }

    func testTheRowIsMirroredWhenTheFingerGoesLeft() {
        count = 5
        slide(0.8, 0.7)
        guard let reach = gesture.reach else { return XCTFail("nowhere") }
        XCTAssertTrue(reach.choice.isReversed)
        XCTAssertEqual(reach.choice.index, 1)
        XCTAssertTrue((2.95...4.05).contains(reach.position), "\(reach.position)")
        slide(0.7, 0.1)
        XCTAssertEqual(gesture.reach?.position ?? .nan, 0.5, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(gesture.reach?.past ?? .nan, 0)
    }

    func testCatchesUpWhenItIsKnownLaterHowManyThereAre() {
        slide(0.3, 0.52)
        let expected = gesture.choice
        frame([])
        count = 0
        XCTAssertTrue(slide(0.3, 0.52).isEmpty)
        XCTAssertNil(gesture.choice)
        count = 10
        XCTAssertNotNil(frame([Touch(id: 1, x: 0.52, y: 0.6)]))
        XCTAssertEqual(gesture.choice, expected)
        // From then on, the row stays as it is.
        count = 3
        frame([Touch(id: 1, x: 0.53, y: 0.6)])
        XCTAssertEqual(gesture.choice?.count, 10)
    }

    func testABoardAsksAgainWhileItIsUnknown() {
        var board = ControlBoard([Control(.apps, area: .standardSongs)])
        var asked = 0, count = 0
        func frame(_ x: Double) -> ControlBoard.Event? {
            board.update(touches: [Touch(id: 1, x: x, y: 0.6)], triggerHeld: true, time: 0) { _ in 0 } count: {
                asked += 1
                return count
            }
        }
        XCTAssertEqual(frame(0.3)?.gesture, .began)
        XCTAssertNil(frame(0.35))
        count = 4
        XCTAssertEqual(frame(0.35)?.gesture, .chose(Choice(index: 1, count: 4)))
        XCTAssertEqual(asked, 2)
        _ = frame(0.36)
        XCTAssertEqual(asked, 2)
    }

    func testEitherWayGoesToTheOneBefore() {
        XCTAssertEqual(slide(0.5, 0.55).map(\.index), [1])
        XCTAssertEqual(gesture.choice, Choice(index: 1, count: 10))
        XCTAssertEqual(gesture.choice?.place, 1)
        frame([])
        XCTAssertEqual(slide(0.5, 0.45).map(\.index), [1])
        XCTAssertEqual(gesture.choice, Choice(index: 1, count: 10, isReversed: true))
        XCTAssertEqual(gesture.choice?.place, 8)
    }

    func testGoesBackAndForthBetweenTwoWithAShortMovement() {
        count = 2
        for start in [0.06, 0.3, 0.9] {
            let chosen = slide(start, start + 0.04, start, start + 0.04, start)
            XCTAssertEqual(chosen.map(\.index), [1, 0, 1, 0], "\(start)")
            frame([])
        }
    }

    func testGoingTooFarDoesNotMakeTheWayBackLonger() {
        count = 3
        let chosen = slide(0.1, 0.9, 0.6)
        XCTAssertEqual(chosen.map(\.index), [1, 2, 1, 0])
        XCTAssertEqual(chosen[2].at, 0.9 - 0.035, accuracy: 0.002)
        // The same at the other end.
        XCTAssertEqual(slide(0.3, 0.34).map(\.index), [1])
    }

    func testTheWayIsNeverLongHoweverFewThereAre() {
        count = 3
        let chosen = slide(0.1, 0.5)
        XCTAssertEqual(chosen[0].at, 0.135, accuracy: 0.002)
        XCTAssertEqual(chosen[1].at, 0.235, accuracy: 0.002)
    }

    func testAllOfThemFitWhereThereIsLessRoom() {
        XCTAssertEqual(slide(0.5, 0.95).map(\.index), Array(1...9))
        frame([])
        XCTAssertEqual(slide(0.5, 0.05).map(\.index), Array(1...9))
        frame([])
        // But never so close together that they are hard to hit.
        XCTAssertLessThan(slide(0.9, 0.95).count, 3)
    }

    func testRestingAndTappingDoNothing() {
        XCTAssertEqual(frame([Touch(id: 1, x: 0.5, y: 0.6)]), .began)
        XCTAssertNil(frame([Touch(id: 1, x: 0.51, y: 0.6)]))
        XCTAssertTrue(gesture.canBeInterrupted)
        XCTAssertNil(frame([Touch(id: 1, x: 0.52, y: 0.6)]))
        XCTAssertFalse(gesture.canBeInterrupted)
        XCTAssertEqual(gesture.progress, .choose(nil))
        XCTAssertEqual(frame([]), .ended(wasTap: false))
    }

    func testDoesNotFlickerAtABorder() {
        _ = slide(0.3, 0.337)
        XCTAssertEqual(gesture.choice?.index, 1)
        XCTAssertEqual(slide(0.334, 0.337, 0.334, 0.337).count, 0)
    }

    func testAloneItDoesNothing() {
        count = 1
        XCTAssertEqual(slide(0.1, 0.9, 0.1).count, 0)
        XCTAssertFalse(gesture.canBeInterrupted)
        XCTAssertNil(gesture.choice)
    }

    func testAnUprightOneGoesUpAndDown() {
        gesture.area = PadArea(left: 0.4, right: 0.6, bottom: 0.1, top: 0.9)
        XCTAssertEqual(slide(0.1, 0.9, 0.1, isUpright: true).map(\.index), Array(1...9) + (0...8).reversed())
        frame([])
        XCTAssertEqual(slide(0.5, 0.4, isUpright: true).map(\.index).first, 1)
        XCTAssertEqual(gesture.choice?.isReversed, true)
    }

    func testAFastFingerSkipsThoseBetween() {
        frame([Touch(id: 1, x: 0.05, y: 0.6)])
        XCTAssertEqual(frame([Touch(id: 1, x: 0.5, y: 0.6)]), .chose(Choice(index: 5, count: 10)))
    }

    func testReleasingTheKeyEndsIt() {
        _ = slide(0.3, 0.5)
        XCTAssertEqual(frame([Touch(id: 1, x: 0.5, y: 0.6)], held: false), .ended(wasTap: false))
        XCTAssertNil(frame([Touch(id: 1, x: 0.5, y: 0.2)]))
    }
}
