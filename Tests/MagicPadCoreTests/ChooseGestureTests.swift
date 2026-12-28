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

    /// The next finger starts from the beginning.
    private func letGoOfTheKey() { frame([], held: false) }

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
        XCTAssertEqual(frame([], held: false), .ended)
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

    func testToTheLeftItGoesRoundToTheLastOne() {
        count = 5
        // Before that, it leans to the left.
        slide(0.8, 0.782)
        XCTAssertEqual(gesture.reach?.choice, Choice(index: 0, count: 5))
        XCTAssertTrue((0.05..<0.45).contains(gesture.reach?.position ?? .nan), "\(gesture.reach?.position ?? .nan)")
        XCTAssertEqual(slide(0.782, 0.75).map(\.index), [4])
        XCTAssertTrue((4.5...5.05).contains(gesture.reach?.position ?? .nan), "\(gesture.reach?.position ?? .nan)")
        XCTAssertEqual(slide(0.75, 0.1).map(\.index), [3, 2, 1])
        // The way ends at the one next to where it began.
        XCTAssertEqual(gesture.reach?.position ?? .nan, 1.5, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(gesture.reach?.past ?? .nan, 0)
        XCTAssertEqual(slide(0.1, 0.9).map(\.index), [2, 3, 4, 0])
    }

    func testComingBackStopsAtTheFirstOneUntilThePauseThere() {
        count = 5
        var time = 0.0
        func go(from start: Double, to end: Double) -> [Int] {
            (0...100).compactMap {
                time += 0.005
                let touch = Touch(id: 1, x: start + (end - start) * Double($0) / 100, y: 0.6)
                guard case .chose(let choice) = gesture.update(touches: [touch], triggerHeld: true, time: time, level: { count })
                else { return nil }
                return choice.index
            }
        }
        XCTAssertEqual(go(from: 0.4, to: 0.6), [1, 2])
        // However far it goes.
        XCTAssertEqual(go(from: 0.6, to: 0.2), [1, 0])
        XCTAssertEqual(go(from: 0.2, to: 0.202), [])
        XCTAssertEqual(go(from: 0.202, to: 0.15), [4])
        // The same the other way.
        XCTAssertEqual(go(from: 0.15, to: 0.3), [0])
        XCTAssertEqual(go(from: 0.3, to: 0.3), [])
        XCTAssertEqual(go(from: 0.3, to: 0.35), [1])
        // A slow finger also gets on.
        XCTAssertEqual(go(from: 0.35, to: 0.3), [0])
        XCTAssertEqual((0..<8).flatMap { go(from: 0.3 + Double($0) * 0.005, to: 0.305 + Double($0) * 0.005) }, [1])
    }

    func testCatchesUpWhenItIsKnownLaterHowManyThereAre() {
        slide(0.3, 0.52)
        let expected = gesture.choice
        letGoOfTheKey()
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

    func testOneWayGoesToTheOneBeforeAndTheOtherToTheLast() {
        XCTAssertEqual(slide(0.5, 0.55).map(\.index), [1])
        XCTAssertEqual(gesture.choice, Choice(index: 1, count: 10))
        letGoOfTheKey()
        XCTAssertEqual(slide(0.5, 0.45).map(\.index), [9])
        XCTAssertEqual(gesture.choice, Choice(index: 9, count: 10))
    }

    func testGoesBackAndForthBetweenTwoWithAShortMovement() {
        count = 2
        for start in [0.06, 0.3, 0.9] {
            let chosen = slide(start, start + 0.04, start, start + 0.04, start)
            XCTAssertEqual(chosen.map(\.index), [1, 0, 1, 0], "\(start)")
            letGoOfTheKey()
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
        letGoOfTheKey()
        XCTAssertEqual(slide(0.5, 0.05).map(\.index), (1...9).reversed())
        letGoOfTheKey()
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
        XCTAssertEqual(frame([]), .lifted(wasTap: false))
    }

    func testTellsWhereAFingerRestsUntilItMoves() {
        XCTAssertNil(gesture.rest(count: 5))
        frame([Touch(id: 1, x: 0.3, y: 0.6)])
        XCTAssertNil(gesture.rest(count: 0))
        XCTAssertEqual(gesture.rest(count: 5), Reach(choice: Choice(index: 0, count: 5), position: 0.5))
        XCTAssertEqual(gesture.rest(count: 5)?.isAtRest, true)
        slide(0.3, 0.33)
        XCTAssertNil(gesture.rest(count: 5))
        XCTAssertEqual(gesture.reach?.isAtRest, false)
        letGoOfTheKey()
        XCTAssertNil(gesture.rest(count: 5))
        // It is the same everywhere.
        frame([Touch(id: 1, x: 0.9, y: 0.6)])
        XCTAssertEqual(gesture.rest(count: 5), Reach(choice: Choice(index: 0, count: 5), position: 0.5))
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
        letGoOfTheKey()
        XCTAssertEqual(slide(0.5, 0.4, isUpright: true).map(\.index).first, 9)
    }

    func testAFastFingerSkipsThoseBetween() {
        frame([Touch(id: 1, x: 0.05, y: 0.6)])
        XCTAssertEqual(frame([Touch(id: 1, x: 0.5, y: 0.6)]), .chose(Choice(index: 5, count: 10)))
    }

    func testReleasingTheKeyEndsIt() {
        _ = slide(0.3, 0.5)
        XCTAssertEqual(frame([Touch(id: 1, x: 0.5, y: 0.6)], held: false), .ended)
        XCTAssertNil(frame([Touch(id: 1, x: 0.5, y: 0.2)]))
    }

    func testAShortControlHasRoomForAllOfThem() {
        gesture.area = PadArea(left: 0.3, right: 0.7, bottom: 0.5, top: 0.75)
        let chosen = slide(0.3, 0.7)
        XCTAssertEqual(chosen.map(\.index), Array(1...9))
        letGoOfTheKey()
        XCTAssertEqual(slide(0.7, 0.3).map(\.index), (1...9).reversed())
        letGoOfTheKey()
        // With fewer, the steps don't get longer than on a control across the whole trackpad.
        count = 3
        XCTAssertLessThan(slide(0.3, 0.7).last?.at ?? 1, 0.5)
        letGoOfTheKey()
        // From its end, they are as short as from its middle, and there is no jump to the last one.
        count = 5
        let steps = slide(0.68, 0.95).map(\.at)
        XCTAssertEqual(steps.count, 4)
        XCTAssertEqual(steps[2] - steps[1], 0.2 / 4.3, accuracy: 0.003)
    }

    func testAShortControlTakesAShorterWayThanALongOne() {
        count = 6
        let long = slide(0.35, 0.95).last?.at ?? 0
        letGoOfTheKey()
        gesture.area = PadArea(left: 0.3, right: 0.6, bottom: 0.5, top: 0.75)
        let short = slide(0.35, 0.95).last?.at ?? 1
        XCTAssertLessThan(short, 0.6)
        XCTAssertGreaterThan(long, 0.7)
    }

    // MARK: Parts

    /// Moves in a straight line in small steps, and returns what happened.
    @discardableResult
    private func go(from start: (Double, Double), to end: (Double, Double)) -> [GestureEvent] {
        (0...60).compactMap {
            let share = Double($0) / 60
            return frame([Touch(id: 1, x: start.0 + (end.0 - start.0) * share, y: start.1 + (end.1 - start.1) * share)])
        }
    }

    func testGoesDownToThePartsAndUpAgain() {
        count = 5
        gesture.parts = Parts(count: 3, first: 1)
        XCTAssertEqual(go(from: (0.3, 0.6), to: (0.36, 0.6)), [.began, .chose(Choice(index: 1, count: 5))])
        XCTAssertNil(gesture.partReach)
        XCTAssertEqual(go(from: (0.36, 0.6), to: (0.36, 0.52)), [.chosePart(Choice(index: 1, count: 3))])
        XCTAssertEqual(gesture.partReach?.choice, Choice(index: 1, count: 3))
        XCTAssertEqual(gesture.partReach?.position ?? .nan, 1.5, accuracy: 0.0001)
        // What it came from doesn't change down there.
        XCTAssertEqual(go(from: (0.36, 0.52), to: (0.5, 0.52)), [.chosePart(Choice(index: 2, count: 3))])
        XCTAssertEqual(go(from: (0.5, 0.52), to: (0.2, 0.52)).last, .chosePart(Choice(index: 0, count: 3)))
        XCTAssertEqual(gesture.choice?.index, 1)
        XCTAssertEqual(gesture.reach?.position, 1.5)
        // Up again, it goes on with the row from there.
        XCTAssertEqual(go(from: (0.2, 0.52), to: (0.2, 0.6)), [])
        XCTAssertNil(gesture.partReach)
        gesture.parts = .none
        XCTAssertEqual(go(from: (0.2, 0.6), to: (0.3, 0.6)).first, .chose(Choice(index: 2, count: 5)))
    }

    func testTellsHowFarItIsOnTheWayDownAndUp() {
        count = 5
        gesture.parts = Parts(count: 3, first: 1)
        _ = go(from: (0.3, 0.6), to: (0.36, 0.6))
        XCTAssertEqual(gesture.reach?.climb ?? .nan, 0, accuracy: 0.0001)
        _ = go(from: (0.36, 0.6), to: (0.36, 0.58))
        XCTAssertNil(gesture.partReach)
        XCTAssertEqual(gesture.reach?.climb ?? .nan, 0.02 / PadAxis.proportion / 0.035, accuracy: 0.01)
        _ = go(from: (0.36, 0.58), to: (0.36, 0.52))
        XCTAssertEqual(gesture.reach?.climb, 0)
        XCTAssertEqual(gesture.partReach?.climb ?? .nan, 0, accuracy: 0.0001)
        _ = go(from: (0.36, 0.52), to: (0.36, 0.534))
        XCTAssertEqual(gesture.partReach?.climb ?? .nan, 0.014 / PadAxis.proportion / 0.028, accuracy: 0.01)
        // Without windows, there is nothing to go down to.
        gesture.parts = .none
        _ = go(from: (0.36, 0.534), to: (0.36, 0.6))
        _ = go(from: (0.36, 0.6), to: (0.36, 0.57))
        XCTAssertEqual(gesture.reach?.climb, 0)
    }

    func testGoesStraightDownFromTheFirstOne() {
        count = 5
        gesture.parts = Parts(count: 2, first: 0)
        XCTAssertEqual(go(from: (0.3, 0.6), to: (0.3, 0.5)), [.began, .chosePart(Choice(index: 0, count: 2))])
        XCTAssertEqual(gesture.reach?.choice, Choice(index: 0, count: 5))
        XCTAssertFalse(gesture.canBeInterrupted)
        // And up again, where either way is still free.
        XCTAssertEqual(go(from: (0.3, 0.5), to: (0.3, 0.6)), [])
        XCTAssertEqual(go(from: (0.3, 0.6), to: (0.25, 0.6)), [.chose(Choice(index: 4, count: 5))])
    }

    func testGoesStraightDownWhenItIsKnownLaterHowManyThereAre() {
        count = 0
        frame([Touch(id: 1, x: 0.3, y: 0.6)])
        count = 5
        gesture.parts = Parts(count: 2, first: 1)
        XCTAssertEqual(go(from: (0.3, 0.6), to: (0.3, 0.5)), [.chosePart(Choice(index: 1, count: 2))])
        XCTAssertEqual(gesture.reach?.choice, Choice(index: 0, count: 5))
    }

    func testTheOnlyAppCanHaveSeveralWindows() {
        count = 1
        gesture.parts = Parts(count: 2, first: 0)
        XCTAssertEqual(go(from: (0.3, 0.6), to: (0.3, 0.5)), [.began, .chosePart(Choice(index: 0, count: 2))])
        XCTAssertEqual(go(from: (0.3, 0.5), to: (0.4, 0.5)), [.chosePart(Choice(index: 1, count: 2))])
    }

    func testWithoutPartsItDoesNotMatterHowHighTheFingerIs() {
        count = 5
        for parts in [Parts.none, Parts(count: 1, first: 0)] {
            gesture.parts = parts
            XCTAssertEqual(go(from: (0.3, 0.6), to: (0.3, 0.4)), [.began])
            XCTAssertNil(gesture.partReach)
            XCTAssertEqual(go(from: (0.3, 0.4), to: (0.36, 0.5)), [.chose(Choice(index: 1, count: 5))])
            letGoOfTheKey()
        }
    }

    func testASlantedSlideStaysInTheRow() {
        gesture.parts = Parts(count: 4, first: 0)
        // About 17 degrees down, all the way across the trackpad.
        let events = go(from: (0.1, 0.7), to: (0.9, 0.32))
        XCTAssertNil(gesture.partReach)
        XCTAssertFalse(events.contains { if case .chosePart = $0 { return true } else { return false } })
        XCTAssertEqual(gesture.choice?.index, 9)
    }

    func testASlantedWayDownKeepsTheAppAbove() {
        gesture.parts = Parts(count: 4, first: 0)
        go(from: (0.3, 0.6), to: (0.4, 0.6))
        let index = gesture.choice?.index
        go(from: (0.4, 0.6), to: (0.425, 0.5))
        XCTAssertNotNil(gesture.partReach)
        XCTAssertEqual(gesture.choice?.index, index)
    }

    func testThePartsAreReachedNearTheBottomOfTheTrackpad() {
        gesture.area = PadArea(left: 0, right: 1, bottom: 0, top: 0.2)
        gesture.parts = Parts(count: 3, first: 0)
        XCTAssertEqual(go(from: (0.3, 0.1), to: (0.3, 0.05)), [.began, .chosePart(Choice(index: 0, count: 3))])
    }

    func testAllPartsAreInReachFromAnywhere() {
        for start in [0.06, 0.5, 0.94] {
            for first in [0, 3, 6] {
                gesture.parts = Parts(count: 7, first: first)
                go(from: (start, 0.6), to: (start, 0.5))
                XCTAssertEqual(gesture.partReach?.choice.index, first)
                go(from: (start, 0.5), to: (0.02, 0.5))
                if start > 0.3 { XCTAssertEqual(gesture.partReach?.choice.index, 0, "\(start) \(first)") }
                go(from: (0.02, 0.5), to: (0.98, 0.5))
                XCTAssertEqual(gesture.partReach?.choice.index, 6, "\(start) \(first)")
                letGoOfTheKey()
            }
        }
    }

    func testUpwardsNothingHappens() {
        count = 5
        gesture.parts = Parts(count: 3, first: 0)
        XCTAssertEqual(go(from: (0.3, 0.6), to: (0.3, 0.8)), [.began])
        XCTAssertNil(gesture.partReach)
    }

    func testOnAnUprightOneThePartsAreToTheSide() {
        count = 5
        gesture.area = PadArea(left: 0.1, right: 0.3, bottom: 0.1, top: 0.9)
        gesture.parts = Parts(count: 3, first: 0)
        XCTAssertEqual(go(from: (0.2, 0.4), to: (0.26, 0.4)).last, .chosePart(Choice(index: 0, count: 3)))
        letGoOfTheKey()
        gesture.area = PadArea(left: 0.8, right: 1, bottom: 0.1, top: 0.9)
        XCTAssertEqual(go(from: (0.9, 0.4), to: (0.84, 0.4)).last, .chosePart(Choice(index: 0, count: 3)))
    }

    func testABoardAsksForThePartsOfWhatIsChosen() {
        var board = ControlBoard([Control(.apps, area: .standardSongs)])
        var asked: [Int] = []
        func frame(_ x: Double, _ y: Double) -> GestureEvent? {
            board.update(touches: [Touch(id: 1, x: x, y: y)], triggerHeld: true, time: 0) { _ in 0 } count: { 3 } parts: {
                asked.append($0)
                return $0 == 1 ? Parts(count: 2, first: 1) : .none
            }?.gesture
        }
        XCTAssertEqual(frame(0.3, 0.6), .began)
        XCTAssertEqual(frame(0.35, 0.6), .chose(Choice(index: 1, count: 3)))
        XCTAssertEqual(frame(0.35, 0.53), .chosePart(Choice(index: 1, count: 2)))
        XCTAssertEqual(asked, [0, 1])
        XCTAssertEqual(board.partReach?.choice, Choice(index: 1, count: 2))
        XCTAssertEqual(board.reach?.choice, Choice(index: 1, count: 3))
    }
}
