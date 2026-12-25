import XCTest
@testable import MagicPadCore

final class TurnTests: XCTestCase {
    private let volume = Control(.volume, area: .standardVolume)

    private func slide(_ area: PadArea, jumps: Bool = false, from start: (Double, Double), to end: (Double, Double)) -> Double {
        var gesture = SlideGesture(area: area, jumpsToFinger: jumps)
        for step in 0...50 {
            let part = Double(step) / 50
            let touch = Touch(id: 1, x: start.0 + (end.0 - start.0) * part, y: start.1 + (end.1 - start.1) * part)
            _ = gesture.update(touches: [touch], triggerHeld: true, time: 0) { 0.5 }
        }
        return gesture.level ?? -1
    }

    func testTurningKeepsThePlaceAndTurningAgainUndoesIt() {
        let turned = volume.turned(around: [.standardSongs])
        XCTAssertEqual(turned?.axis, .upright)
        XCTAssertEqual(turned?.area.saved, [0, 1, 0.8, 1, 1])
        XCTAssertEqual(turned?.turned(around: [.standardSongs]), volume)
    }

    func testATallOneCanBeUsedAcross() {
        let tall = Control(.songs, area: PadArea(left: 0.4, right: 0.6, bottom: 0, top: 1))
        XCTAssertEqual(tall.axis, .upright)
        let turned = tall.turned(around: [])
        XCTAssertEqual(turned?.area.saved, [0.4, 0.6, 0, 1, 0])
        // It stays like that in another shape.
        XCTAssertEqual(turned?.dragged(.top, x: 0, y: -0.8).axis, .across)
        XCTAssertEqual(turned?.dragged(.right, x: 0.4, y: 0).axis, .across)
    }

    func testSlidesGoTheWayItWasTurned() {
        let area = volume.turned(around: [])!.area
        XCTAssertGreaterThan(slide(area, from: (0.5, 0.82), to: (0.5, 0.92)), 0.7)
        XCTAssertLessThan(slide(area, from: (0.5, 0.92), to: (0.5, 0.82)), 0.3)
        XCTAssertEqual(slide(area, from: (0.2, 0.9), to: (0.8, 0.9)), 0.5)
    }

    /// Even as low as it can be, and at an edge that fingers don't quite reach.
    func testALowOneGrowsEnoughToSlideOn() {
        for bottom in [0, 0.5, 0.92] {
            let low = Control(.volume, area: PadArea(left: 0, right: 1, bottom: bottom, top: bottom + 0.08))
            let area = low.turned(around: [])!.area
            XCTAssertEqual(area.size.height, 0.16, accuracy: 1e-9)
            XCTAssertEqual(slide(area, jumps: true, from: (0.5, area.bottom + 0.01), to: (0.5, area.top)), 1, accuracy: 0.01)
        }
        let low = Control(.volume, area: PadArea(left: 0, right: 1, bottom: 0.92, top: 1))
        XCTAssertNil(low.turned(around: [PadArea(left: 0, right: 1, bottom: 0, top: 0.92)]))
    }

    func testItIsSaved() {
        let controls = [volume.turned(around: [])!]
        XCTAssertEqual(Control.load(Control.save(controls)), controls)
    }
}
