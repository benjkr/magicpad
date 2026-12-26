import XCTest
@testable import MagicPadCore

final class BoxTests: XCTestCase {
    private let screen = Box(x: 0, y: 0, width: 1440, height: 875)
    private let panel = Box(x: 1032, y: 560, width: 392, height: 300)

    private func place(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> Box {
        panel.moved(beside: Box(x: x, y: y, width: width, height: height), on: screen)
    }

    func testStaysIfItCoversNothing() {
        XCTAssertEqual(place(300, 200, 720, 600), panel)
        XCTAssertEqual(place(900, 100, 500, 460), panel)
    }

    func testGoesToTheSideWithRoom() {
        XCTAssertEqual(place(600, 200, 720, 600), Box(x: 192, y: 560, width: 392, height: 300))
        XCTAssertEqual(place(0, 200, 720, 600), panel)
        let left = Box(x: 16, y: 560, width: 392, height: 300)
        XCTAssertEqual(left.moved(beside: Box(x: 20, y: 200, width: 720, height: 600), on: screen).x, 756)
    }

    func testGoesBelowOrToTheCornerWithoutRoom() {
        XCTAssertEqual(place(360, 420, 740, 450), Box(x: 16, y: 104, width: 392, height: 300))
        XCTAssertEqual(place(360, 200, 740, 600), Box(x: 16, y: 16, width: 392, height: 300))
    }

    func testStaysOnTheScreen() {
        for x in 0...35 {
            for y in 0...10 {
                let new = place(Double(x * 20), Double(y * 25), 740, 600)
                XCTAssertTrue(screen.contains(new))
            }
        }
    }
}
