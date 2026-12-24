import XCTest
@testable import MagicPadCore

final class VolumeAreaTests: XCTestCase {
    func testEdgesStayOnTheTrackpad() {
        var area = VolumeArea.standard
        area.move(.left, to: -0.2)
        area.move(.right, to: 1.4)
        area.move(.bottom, to: -1)
        XCTAssertEqual(area, VolumeArea(left: 0, right: 1, bottom: 0))
    }

    func testAreaCannotBecomeTooSmall() {
        var area = VolumeArea.standard
        area.move(.left, to: 0.99)
        area.move(.bottom, to: 0.99)
        XCTAssertEqual(area.right - area.left, VolumeArea.minWidth, accuracy: 0.0001)
        XCTAssertEqual(area.bottom, 1 - VolumeArea.minHeight, accuracy: 0.0001)
        area = .standard
        area.move(.right, to: 0)
        XCTAssertEqual(area.right, VolumeArea.minWidth, accuracy: 0.0001)
    }

    func testSlidesOnlyStartInsideACustomArea() {
        var strip = VolumeStrip()
        strip.area = VolumeArea(left: 0.2, right: 0.8, bottom: 0.6)
        for outside in [Touch(id: 1, x: 0.1, y: 0.9), Touch(id: 1, x: 0.9, y: 0.9),
                        Touch(id: 1, x: 0.5, y: 0.5)] {
            XCTAssertNil(strip.update(touches: [outside], triggerHeld: true, time: 0, volume: { 0.5 }))
        }
        let inside = Touch(id: 1, x: 0.5, y: 0.65)
        XCTAssertEqual(strip.update(touches: [inside], triggerHeld: true, time: 0, volume: { 0.5 }), .began)
    }

    func testANarrowAreaStillCoversTheWholeRange() {
        var strip = VolumeStrip()
        strip.area = VolumeArea(left: 0.3, right: 0.7, bottom: 0.8)
        for step in 0...100 {
            let touch = Touch(id: 1, x: 0.3 + 0.41 * Double(step) / 100, y: 0.9)
            _ = strip.update(touches: [touch], triggerHeld: true, time: 0, volume: { 0 })
        }
        XCTAssertGreaterThan(strip.level ?? 0, 0.98)
    }
}
