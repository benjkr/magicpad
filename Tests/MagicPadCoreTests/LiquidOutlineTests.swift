import XCTest
@testable import MagicPadCore

final class LiquidOutlineTests: XCTestCase {
    private func area(_ line: [LiquidOutline.Point]) -> Double {
        zip(line, line.dropFirst() + line.prefix(1)).reduce(0) { $0 + ($1.0.x * $1.1.y - $1.1.x * $1.0.y) / 2 }
    }

    private func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> LiquidBox {
        LiquidBox(x: x, y: y, width: width, height: height, radius: 20)
    }

    func testOneBoxKeepsItsShape() {
        let lines = LiquidOutline.lines(around: [box(200, 50, 300, 80)], blend: 14)
        XCTAssertEqual(lines.count, 1)
        // The corners take away a little, and rounding the line a bit more.
        XCTAssertEqual(area(lines[0]), 300 * 80 - (4 - Double.pi) * 400, accuracy: 60)
        XCTAssertEqual(lines[0].map(\.x).min() ?? 0, 50, accuracy: 0.01)
        XCTAssertEqual(lines[0].map(\.y).max() ?? 0, 90, accuracy: 0.01)
    }

    func testBoxesWithAGapStayApart() {
        let lines = LiquidOutline.lines(around: [box(200, 50, 300, 80), box(200, 154, 400, 100)], blend: 14)
        XCTAssertEqual(lines.count, 2)
    }

    func testABridgeMakesThemOneWithoutSharpCorners() {
        let boxes = [box(200, 50, 300, 80), box(200, 154, 400, 100), box(120, 100, 54, 80)]
        let lines = LiquidOutline.lines(around: boxes, blend: 14)
        XCTAssertEqual(lines.count, 1)
        XCTAssertGreaterThan(area(lines[0]), 64_000)
        // It never turns by much from one point to the next.
        let line = lines[0]
        for index in line.indices {
            let a = line[index], b = line[(index + 2) % line.count], c = line[(index + 4) % line.count]
            let cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x), dot = (b.x - a.x) * (c.x - b.x) + (b.y - a.y) * (c.y - b.y)
            XCTAssertGreaterThan(dot, abs(cross) * 0.5)
        }
    }

    func testPartsOverEachOtherDontBulgeOut() {
        let parts = [box(100, 50, 100, 60), box(120, 50, 80, 50), box(140, 50, 90, 60)]
        let lines = LiquidOutline.lines(around: parts, blend: 20)
        XCTAssertEqual(lines.count, 1)
        let heights = lines[0].filter { abs($0.x - 120) < 40 }.map { abs($0.y - 50) }
        XCTAssertEqual(heights.min() ?? 0, 30, accuracy: 0.4)
        XCTAssertEqual(heights.max() ?? 0, 30, accuracy: 0.4)
    }

    func testNothingIsNothing() {
        XCTAssertTrue(LiquidOutline.lines(around: [], blend: 14).isEmpty)
    }
}
