import XCTest
@testable import MagicPadCore

final class ControlBoardTests: XCTestCase {
    private var board = ControlBoard()
    private var time = 0.0

    override func setUp() {
        board = ControlBoard()
        time = 0
    }

    @discardableResult
    private func frame(_ touches: Touch..., held: Bool = true) -> ControlBoard.Event? {
        time += 0.01
        return board.update(touches: touches, triggerHeld: held, time: time) { _ in 0.5 }
    }

    private func finger(_ x: Double, _ y: Double, id: Int32 = 1) -> Touch { Touch(id: id, x: x, y: y) }

    func testEveryControlGetsItsOwnFingers() {
        board.controls = Control.standard + [
            Control(.brightness, area: PadArea(left: 0, right: 0.5, bottom: 0.2, top: 0.4)),
            Control(.lockScreen, area: PadArea(left: 0.6, right: 0.8, bottom: 0.2, top: 0.4)),
        ]
        XCTAssertEqual(frame(finger(0.2, 0.3)), .init(.brightness, .began))
        guard case .changed(let level) = frame(finger(0.3, 0.3))?.gesture else { return XCTFail() }
        XCTAssertGreaterThan(level, 0.6)
        XCTAssertEqual(frame(), .init(.brightness, .ended(wasTap: false)))
        XCTAssertEqual(frame(finger(0.7, 0.3)), .init(.lockScreen, .began))
        XCTAssertEqual(frame(), .init(.lockScreen, .ended(wasTap: true)))
        XCTAssertNil(frame(finger(0.7, 0.1)))
        XCTAssertNil(board.kind)
        XCTAssertNil(board.cancel())
        frame(finger(0.7, 0.3))
        XCTAssertEqual(board.cancel(), .init(.lockScreen, .ended(wasTap: false)))
    }

    func testAButtonOnlyReactsToATap() {
        board.controls = [Control(.darkMode, area: PadArea(left: 0.2, right: 0.8, bottom: 0.2, top: 0.8))]
        frame(finger(0.4, 0.5))
        XCTAssertNil(frame(finger(0.6, 0.5)))
        XCTAssertEqual(frame(), .init(.darkMode, .ended(wasTap: false)))
    }

    func testATapOnASliderWithoutOneDoesNothing() {
        board.controls = [Control(.brightness, area: .standardVolume)]
        frame(finger(0.4, 0.9))
        XCTAssertEqual(frame(), .init(.brightness, .ended(wasTap: false)))
    }

    func testAFingerHigherUpTakesOverFromOneThatRests() {
        XCTAssertEqual(frame(finger(0.5, 0.6)), .init(.songs, .began))
        XCTAssertEqual(frame(finger(0.5, 0.6), finger(0.3, 0.9, id: 2)), .init(.volume, .began))
        XCTAssertEqual(board.touchID, 2)
        XCTAssertNil(frame(finger(0.5, 0.6), finger(0.3, 0.9, id: 2)))
        XCTAssertEqual(frame(finger(0.5, 0.6)), .init(.volume, .ended(wasTap: true)))
    }

    func testAFingerLowerDownNeverTakesOver() {
        frame(finger(0.3, 0.9))
        XCTAssertNil(frame(finger(0.3, 0.9), finger(0.5, 0.6, id: 2)))
        XCTAssertEqual(board.kind, .volume)
    }

    func testASwipeThatEndsOnAnotherControlStaysASwipe() {
        frame(finger(0.3, 0.6))
        XCTAssertEqual(frame(finger(0.6, 0.7)), .init(.songs, .skipped(.next)))
        XCTAssertNil(frame(finger(0.9, 0.9)))
        XCTAssertEqual(board.kind, .songs)
    }

    func testNothingTakesOverFromASlide() {
        board.controls = [
            Control(.songs, area: .standardVolume), Control(.volume, area: .standardSongs),
        ]
        frame(finger(0.3, 0.6))
        frame(finger(0.4, 0.6))
        XCTAssertEqual(frame(finger(0.5, 0.6), finger(0.5, 0.9, id: 2))?.kind, .volume)
    }

    func testControlsAreRemembered() {
        let controls = [
            Control(.screenshot, area: PadArea(left: 0.1, right: 0.3, bottom: 0.1, top: 0.4)),
            Control(.volume, area: .standardVolume),
        ]
        var saved = Control.save(controls)
        XCTAssertEqual(Control.load(saved), controls)
        saved["somethingNewer"] = [0, 1, 0, 1]
        saved["mute"] = [0]
        XCTAssertEqual(Control.load(saved), controls)
        XCTAssertEqual(Control.load([:]), [])
    }

    func testTakesOverTheAreasOfOlderVersions() {
        XCTAssertEqual(Control.load(volumeArea: nil, songArea: nil), Control.standard)
        XCTAssertEqual(Control.load(volumeArea: [0.1, 0.9, 0.7], songArea: [0, 1, 0.1, 0.3]), [
            Control(.songs, area: PadArea(left: 0, right: 1, bottom: 0.1, top: 0.3)),
            Control(.volume, area: PadArea(left: 0.1, right: 0.9, bottom: 0.7, top: 1)),
        ])
        let moved = Control.load(volumeArea: [0, 1, 0.5, 0.75], songArea: nil)
        XCTAssertFalse(moved[0].area.overlaps(moved[1].area))
    }
}
