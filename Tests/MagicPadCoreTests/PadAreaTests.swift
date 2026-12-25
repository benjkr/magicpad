import XCTest
@testable import MagicPadCore

final class PadAreaTests: XCTestCase {
    private let middle = PadArea(left: 0.3, right: 0.7, bottom: 0.4, top: 0.6)

    func testEdgesStayOnTheTrackpad() {
        XCTAssertEqual(middle.dragged([.left, .bottom], x: -2, y: -2), PadArea(left: 0, right: 0.7, bottom: 0, top: 0.6))
        XCTAssertEqual(middle.dragged([.right, .top], x: 2, y: 2), PadArea(left: 0.3, right: 1, bottom: 0.4, top: 1))
    }

    func testAnEdgeMovesOnlyInItsOwnDirection() {
        let area = middle.dragged(.top, x: 0.2, y: 0.1)
        XCTAssertEqual(area.top, 0.7, accuracy: 0.0001)
        XCTAssertEqual(area, PadArea(left: 0.3, right: 0.7, bottom: 0.4, top: area.top))
    }

    func testAreaCannotBecomeTooSmall() {
        for (edges, x, y) in [(PadArea.Edges([.left, .bottom]), 2.0, 2.0), (PadArea.Edges([.right, .top]), -2.0, -2.0)] {
            let area = middle.dragged(edges, x: x, y: y)
            XCTAssertEqual(area.right - area.left, PadArea.Size.minForSlides.width, accuracy: 0.0001)
            XCTAssertEqual(area.top - area.bottom, PadArea.Size.minForSlides.height, accuracy: 0.0001)
        }
    }

    func testMovingKeepsTheSizeAndStopsAtTheTrackpadsEdges() {
        let moved = middle.dragged(.all, x: 0.1, y: -0.2)
        XCTAssertEqual(moved.left, 0.4, accuracy: 0.0001)
        XCTAssertEqual(moved.bottom, 0.2, accuracy: 0.0001)
        for direction in [-2.0, 2.0] {
            let area = middle.dragged(.all, x: direction, y: direction)
            XCTAssertEqual(area.right - area.left, 0.4, accuracy: 0.0001)
            XCTAssertEqual(area.top - area.bottom, 0.2, accuracy: 0.0001)
            XCTAssertEqual(direction < 0 ? area.left : area.right, direction < 0 ? 0 : 1)
            XCTAssertEqual(direction < 0 ? area.bottom : area.top, direction < 0 ? 0 : 1)
        }
    }

    func testEdgesStopAtOtherAreas() {
        let above = PadArea(left: 0, right: 1, bottom: 0.8, top: 1)
        let beside = PadArea(left: 0.8, right: 1, bottom: 0.3, top: 0.7)
        XCTAssertEqual(middle.dragged(.top, x: 0, y: 1, around: [above, beside]).top, 0.8)
        XCTAssertEqual(middle.dragged(.right, x: 1, y: 0, around: [above, beside]).right, 0.8)
        XCTAssertEqual(middle.dragged(.left, x: -1, y: 0, around: [above, beside]).left, 0)
        // It can still get away from an area that it touches.
        let touching = PadArea(left: 0.3, right: 0.7, bottom: 0.5, top: 0.8)
        XCTAssertEqual(touching.dragged(.top, x: 0, y: -0.1, around: [above]).top, 0.7, accuracy: 0.0001)
    }

    func testCornersStopAtOtherAreas() {
        let diagonal = PadArea(left: 0.8, right: 1, bottom: 0.7, top: 1)
        let area = middle.dragged([.right, .top], x: 1, y: 1, around: [diagonal])
        XCTAssertFalse(area.overlaps(diagonal))
        XCTAssertEqual(area, PadArea(left: 0.3, right: 1, bottom: 0.4, top: 0.7))
    }

    func testMovesToTheNearestPlaceNextToOtherAreas() {
        XCTAssertFalse(PadArea.standardVolume.overlaps(.standardSongs))
        XCTAssertEqual(middle.clear(of: [.standardVolume]), middle)
        let slightlyOver = PadArea(left: 0.2, right: 0.8, bottom: 0.65, top: 0.85)
        let place = slightlyOver.clear(of: [.standardVolume])
        XCTAssertEqual(place?.top, 0.8)
        XCTAssertEqual(place?.left, 0.2)
        // There is no room above it, so it goes under it.
        XCTAssertEqual(PadArea.standardVolume.clear(of: [.standardVolume])?.top, 0.8)
        XCTAssertNil(middle.clear(of: [PadArea(left: 0, right: 1, bottom: 0.1, top: 0.9)]))
    }

    func testAreasSavedByOlderVersionsReachTheTop() {
        XCTAssertEqual(PadArea(saved: [0.1, 0.9, 0.7]), PadArea(left: 0.1, right: 0.9, bottom: 0.7, top: 1))
        XCTAssertEqual(PadArea(saved: middle.saved), middle)
        XCTAssertNil(PadArea(saved: [0.1]))
    }

    func testSlidesOnlyStartInsideACustomArea() {
        var gesture = SlideGesture()
        gesture.area = PadArea(left: 0.2, right: 0.8, bottom: 0.3, top: 0.6)
        for outside in [Touch(id: 1, x: 0.1, y: 0.5), Touch(id: 1, x: 0.9, y: 0.5),
                        Touch(id: 1, x: 0.5, y: 0.2), Touch(id: 1, x: 0.5, y: 0.7)] {
            XCTAssertNil(gesture.update(touches: [outside], triggerHeld: true, time: 0, level: { 0.5 }))
        }
        let inside = Touch(id: 1, x: 0.5, y: 0.45)
        XCTAssertEqual(gesture.update(touches: [inside], triggerHeld: true, time: 0, level: { 0.5 }), .began)
    }

    func testANarrowAreaStillCoversTheWholeRange() {
        var gesture = SlideGesture()
        gesture.area = PadArea(left: 0.3, right: 0.7, bottom: 0.4, top: 0.6)
        for step in 0...100 {
            let touch = Touch(id: 1, x: 0.3 + 0.41 * Double(step) / 100, y: 0.5)
            _ = gesture.update(touches: [touch], triggerHeld: true, time: 0, level: { 0 })
        }
        XCTAssertGreaterThan(gesture.level ?? 0, 0.98)
    }

    func testATallAreaSlidesUpAndDown() {
        var gesture = SlideGesture()
        gesture.area = PadArea(left: 0.4, right: 0.6, bottom: 0, top: 1)
        XCTAssertEqual(gesture.area.axis, .upright)
        for step in 0...100 {
            let touch = Touch(id: 1, x: 0.5, y: 0.05 + 0.9 * Double(step) / 100)
            _ = gesture.update(touches: [touch], triggerHeld: true, time: 0, level: { 0 })
        }
        XCTAssertGreaterThan(gesture.level ?? 0, 0.98)
        // Sideways changes nothing.
        let level = gesture.level
        _ = gesture.update(touches: [Touch(id: 1, x: 0.1, y: 0.95)], triggerHeld: true, time: 0, level: { 0 })
        XCTAssertEqual(gesture.level ?? 0, level ?? 1, accuracy: 0.0001)
    }

    func testGetsSmallerWhereItWouldNotFit() {
        let above = PadArea(left: 0, right: 1, bottom: 0.5, top: 1)
        let below = PadArea(left: 0, right: 0.8, bottom: 0, top: 0.5)
        let button = Control(.lockScreen, x: 0.5, y: 0.5)
        XCTAssertEqual(button.placed(around: []), button)
        XCTAssertEqual(button.placed(around: [above, below])?.area.size.width ?? 0, button.area.size.width, accuracy: 0.0001)
        let slider = Control(.brightness, x: 0.5, y: 0.5).placed(around: [above, below])
        XCTAssertEqual(slider?.area.left ?? 0, 0.8, accuracy: 0.0001)
        XCTAssertFalse(slider?.area.overlaps(above) ?? true)
        XCTAssertNil(button.placed(around: [above, PadArea(left: 0, right: 0.9, bottom: 0, top: 0.5)]))
    }
}
