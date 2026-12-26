import XCTest
@testable import MagicPadCore

/// What `ControlBoard` does with more fingers than the one that is meant, and with tall controls.
final class SeveralFingersTests: XCTestCase {
    private var board = ControlBoard()
    private var time = 0.0
    private let button = Control(.darkMode, area: PadArea(left: 0.3, right: 0.5, bottom: 0.1, top: 0.3))
    /// Along the left side, with the songs next to it.
    private let tall = [
        Control(.songs, area: PadArea(left: 0.2, right: 1, bottom: 0.5, top: 0.75)),
        Control(.volume, area: PadArea(left: 0, right: 0.2, bottom: 0, top: 1)),
    ]

    override func setUp() {
        board = ControlBoard()
        time = 0
    }

    @discardableResult
    private func frame(_ touches: Touch..., held: Bool = true, after: Double = 0.01) -> ControlBoard.Event? {
        time += after
        return board.update(touches: touches, triggerHeld: held, time: time) { _ in 0.5 }
    }

    private func finger(_ x: Double, _ y: Double, id: Int32 = 1) -> Touch { Touch(id: id, x: x, y: y) }
    private func isTap(_ event: ControlBoard.Event?) -> Bool { event?.gesture == .lifted(wasTap: true) }

    func testChangedControlsDoNotAffectAFingerThatIsOnOne() {
        frame(finger(0.3, 0.9))
        frame(finger(0.4, 0.9))
        board.controls = []
        XCTAssertEqual(frame(finger(0.5, 0.9))?.kind, .volume)
        XCTAssertEqual(frame(), .init(.volume, .lifted(wasTap: false)))
        XCTAssertEqual(frame(held: false), .init(.volume, .ended))
        XCTAssertNil(frame(finger(0.5, 0.9)))
    }

    func testAFingerOnASharedEdgeUsesOnlyOneControl() {
        board.controls = [
            Control(.darkMode, area: PadArea(left: 0, right: 0.5, bottom: 0, top: 0.5)),
            Control(.lockScreen, area: PadArea(left: 0.5, right: 1, bottom: 0, top: 0.5)),
        ]
        XCTAssertEqual(frame(finger(0.5, 0.5))?.gesture, .began)
        let kind = board.kind
        XCTAssertNil(frame(finger(0.5, 0.5)))
        XCTAssertEqual(frame()?.kind, kind)
        XCTAssertNil(frame())
    }

    func testAPalmLowOnATallControlDoesNotStopASwipe() {
        board.controls = tall
        frame(finger(0.4, 0.6))
        XCTAssertNil(frame(finger(0.45, 0.6), finger(0.1, 0.1, id: 2)))
        XCTAssertEqual(frame(finger(0.6, 0.6), finger(0.1, 0.1, id: 2)), .init(.songs, .skipped(.next)))
    }

    func testAFingerHigherUpTakesOverFromAPalmLowOnATallControl() {
        board.controls = tall
        frame(finger(0.1, 0.1, id: 2))
        XCTAssertEqual(frame(finger(0.4, 0.6), finger(0.1, 0.1, id: 2)), .init(.songs, .began))
    }

    func testAFingerThatRestedDoesNotPressAButtonAfterAnotherOne() {
        board.controls = Control.standard + [button]
        frame(finger(0.4, 0.2))
        frame(finger(0.4, 0.2), after: 2)
        XCTAssertEqual(frame(finger(0.4, 0.2), finger(0.5, 0.9, id: 2)), .init(.volume, .began))
        XCTAssertTrue(isTap(frame(finger(0.4, 0.2))))
        XCTAssertNil(frame(finger(0.4, 0.2)))
        XCTAssertEqual(frame(finger(0.4, 0.2), held: false), .init(.volume, .ended))
        XCTAssertEqual(frame(finger(0.4, 0.2)), .init(.darkMode, .began))
        XCTAssertFalse(isTap(frame()), "pressed after resting for two seconds")
    }

    func testATapWithTwoFingersPressesOnlyOnce() {
        board.controls = [button]
        var taps = 0
        for touches in [[finger(0.35, 0.2)], [finger(0.35, 0.2), finger(0.45, 0.2, id: 2)], [finger(0.45, 0.2, id: 2)],
                        [finger(0.45, 0.2, id: 2)], [], []] {
            time += 0.01
            if isTap(board.update(touches: touches, triggerHeld: true, time: time, begin: { _ in 0 })) { taps += 1 }
        }
        XCTAssertEqual(taps, 1)
    }

    func testAFingerThatRestedBeforeTheKeyWasHeldDoesNotPress() {
        board.controls = [button]
        frame(finger(0.4, 0.2), held: false)
        frame(finger(0.4, 0.2), held: false, after: 3)
        frame(finger(0.4, 0.2))
        XCTAssertFalse(isTap(frame(after: 0.1)), "pressed after resting for three seconds")
    }

    func testTallSlidersJumpToTheFingerAlsoNearTheTopEdge() {
        board.jumpsToFinger = true
        board.controls = [Control(.volume, area: PadArea(left: 0.4, right: 0.6, bottom: 0.4, top: 1))]
        frame(finger(0.5, 0.7))
        XCTAssertEqual(frame(finger(0.5, 0.96)), .init(.volume, .changed(1)))
        XCTAssertEqual(frame(finger(0.5, 0.4)), .init(.volume, .changed(0)))
        guard case .changed(let level) = frame(finger(0.5, 0.66))?.gesture else { return XCTFail() }
        XCTAssertEqual(level, 0.5, accuracy: 0.001)
        frame()
        XCTAssertEqual(frame(finger(0.5, 1.02)), .init(.volume, .began))
    }

    func testTheSongsOfOlderVersionsNeverLieUnderTheVolume() {
        for bottom in stride(from: 0.0, through: 0.9, by: 0.05) {
            let loaded = Control.load(volumeArea: [0, 1, bottom], songArea: nil)
            for (index, control) in loaded.enumerated() {
                XCTAssertFalse(loaded.dropFirst(index + 1).contains { $0.area.overlaps(control.area) }, "volume from \(bottom)")
            }
        }
    }

    func testAlsoTriesTheSmallestSize() {
        let tall = Control(.volume, area: PadArea(left: 0, right: 0.2, bottom: 0, top: 1))
        let gap = [PadArea(left: 0, right: 1, bottom: 0.085, top: 1)]
        XCTAssertNotNil(tall.placed(around: gap))
        XCTAssertNotNil(Control(.volume, x: 0.5, y: 0.5).placed(around: gap))
    }
}
