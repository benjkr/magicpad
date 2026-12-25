import XCTest
@testable import MagicPadCore

/// Many random trackpads, always the same ones, to find what a few examples miss.
final class PlacementTests: XCTestCase {
    private var seed: UInt64 = 7

    private func random(_ range: ClosedRange<Double>) -> Double {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return range.lowerBound + (range.upperBound - range.lowerBound) * Double(seed >> 40) / Double(1 << 24)
    }

    private func randomKind() -> ControlKind { ControlKind.allCases[Int(random(0...18.99))] }

    /// Controls put down one after another, like by a user.
    private func randomControls() -> [Control] {
        var controls: [Control] = []
        for _ in 0..<Int(random(0...9)) {
            let new = Control(randomKind(), x: random(-0.2...1.2), y: random(-0.2...1.2))
            if let place = new.placed(around: controls.map(\.area)) { controls.append(place) }
        }
        return controls
    }

    private func isFine(_ area: PadArea, _ kind: ControlKind, around others: [PadArea]) -> Bool {
        area.left >= 0 && area.right <= 1 && area.bottom >= 0 && area.top <= 1
            && area.size.width >= kind.minSize.width - 1e-6 && area.size.height >= kind.minSize.height - 1e-6
            && !others.contains(where: area.overlaps)
    }

    func testWhatIsPutDownIsAlwaysOnTheTrackpadAndFree() {
        for _ in 0..<400 {
            let controls = randomControls()
            for (index, control) in controls.enumerated() {
                var others = controls.map(\.area)
                others.remove(at: index)
                XCTAssertTrue(isFine(control.area, control.kind, around: others), "\(control) \(others)")
            }
        }
    }

    func testDraggingEdgesNeverGoesOverOthers() {
        for _ in 0..<400 {
            let controls = randomControls()
            guard let control = controls.last else { continue }
            let others = controls.dropLast().map(\.area)
            for edges in [PadArea.Edges.left, .right, .top, .bottom, [.left, .top], [.right, .top], [.left, .bottom], [.right, .bottom]] {
                let new = control.dragged(edges, x: random(-1...1), y: random(-1...1), around: others)
                XCTAssertTrue(isFine(new.area, control.kind, around: others), "\(control) \(edges) \(new) \(others)")
            }
        }
    }

    func testMovingAnExistingOneNeverMakesItSmaller() {
        for _ in 0..<400 {
            let controls = randomControls()
            guard let control = controls.last else { continue }
            let others = controls.dropLast().map(\.area)
            let new = control.dragged(.all, x: random(-1...1), y: random(-1...1)).placed(around: others)
            XCTAssertEqual(new?.area.size.width ?? 0, control.area.size.width, accuracy: 1e-6)
            XCTAssertEqual(new?.area.size.height ?? 0, control.area.size.height, accuracy: 1e-6)
        }
    }

    func testTurningKeepsItOnTheTrackpadAndFree() {
        for _ in 0..<400 {
            let controls = randomControls()
            guard let control = controls.last, control.kind.gesture != .press else { continue }
            let others = controls.dropLast().map(\.area)
            guard let new = control.turned(around: others) else { continue }
            XCTAssertEqual(new.axis, control.axis.other)
            XCTAssertTrue(isFine(new.area, control.kind, around: others), "\(control) \(new) \(others)")
            // Also when it is moved or resized after that.
            for edges in [PadArea.Edges.all, .top, .left] {
                let moved = new.dragged(edges, x: random(-1...1), y: random(-1...1), around: others).placed(around: others)
                XCTAssertEqual(moved?.axis, new.axis)
            }
        }
    }

    /// No place on a fine grid is nearer than the one that is found.
    func testFindsTheNearestPlace() {
        for _ in 0..<40 {
            let others = randomControls().map(\.area)
            let wanted = Control(.lockScreen, x: random(0.1...0.9), y: random(0.15...0.85)).area
            let size = wanted.size
            let far = { (area: PadArea) in ((area.left - wanted.left) * 1.6, area.bottom - wanted.bottom) }
            let distance = { (area: PadArea) in far(area).0 * far(area).0 + far(area).1 * far(area).1 }
            let found = wanted.clear(of: others)
            for x in 0...40 {
                for y in 0...40 {
                    let left = (1 - size.width) * Double(x) / 40, bottom = (1 - size.height) * Double(y) / 40
                    let area = PadArea(left: left, right: left + size.width, bottom: bottom, top: bottom + size.height)
                    guard !others.contains(where: area.overlaps) else { continue }
                    XCTAssertGreaterThanOrEqual(distance(area) + 1e-6, found.map(distance) ?? 9)
                }
            }
        }
    }

    /// Fingers beyond the top edge count for a control that is there, also when a calculation is off by a hair.
    func testAtTheTopEdgeItGetsTheFingersBeyondIt() {
        for _ in 0..<4000 {
            for control in randomControls() where control.area.top > 1 - 1e-9 {
                XCTAssertTrue(control.area.contains(Touch(id: 1, x: control.area.left + 0.01, y: 1.01)))
            }
        }
    }
}
