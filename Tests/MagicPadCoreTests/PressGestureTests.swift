import XCTest
@testable import MagicPadCore

final class PressGestureTests: XCTestCase {
    private var gesture = PressGesture(area: PadArea(left: 0.4, right: 0.6, bottom: 0.4, top: 0.6))
    private var time = 0.0

    @discardableResult
    private func frame(_ touches: Touch..., held: Bool = true, after: Double = 0.01) -> GestureEvent? {
        time += after
        return gesture.update(touches: touches, triggerHeld: held, time: time) { 0 }
    }

    private func finger(_ x: Double, _ y: Double, id: Int32 = 1) -> Touch { Touch(id: id, x: x, y: y) }

    func testABriefTouchIsATapAndALongOneIsNot() {
        XCTAssertEqual(frame(finger(0.5, 0.5)), .began)
        XCTAssertNil(frame(finger(0.505, 0.505), after: 0.1))
        XCTAssertEqual(frame(after: 0.1), .ended(wasTap: true))
        frame(finger(0.5, 0.5))
        XCTAssertEqual(frame(after: 0.4), .ended(wasTap: false))
    }

    func testMovingInAnyDirectionIsNotATapAlsoWhenItComesBack() {
        for (x, y) in [(0.52, 0.5), (0.48, 0.5), (0.5, 0.53), (0.5, 0.47)] {
            frame(finger(0.5, 0.5))
            frame(finger(x, y))
            frame(finger(0.5, 0.5))
            XCTAssertEqual(frame(), .ended(wasTap: false), "\(x) \(y)")
        }
        // The next one starts afresh.
        frame(finger(0.5, 0.5))
        XCTAssertEqual(frame(), .ended(wasTap: true))
    }

    func testNeedsTheKeyAndOneFingerInside() {
        XCTAssertNil(frame(finger(0.5, 0.5), held: false))
        XCTAssertNil(frame(finger(0.3, 0.5)))
        XCTAssertNil(frame(finger(0.45, 0.5), finger(0.55, 0.5, id: 2)))
        XCTAssertNil(gesture.touchID)
        frame(finger(0.5, 0.5))
        XCTAssertEqual(frame(finger(0.5, 0.5), held: false), .ended(wasTap: false))
    }
}
