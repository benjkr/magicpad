/// Where a finger has got to in a row of things, like apps.
public struct Choice: Equatable, Sendable {
    /// 0 is what was there before the finger moved.
    public var index: Int
    public var count: Int
    /// Whether the finger goes from right to left, or down. Then the row does too.
    public var isReversed: Bool

    public init(index: Int, count: Int, isReversed: Bool = false) {
        self.index = index
        self.count = count
        self.isReversed = isReversed
    }

    /// Its place from left to right, or from bottom to top.
    public var place: Int { isReversed ? count - 1 - index : index }
}

/// Exactly where a finger is in that row, also between two and before it gets to the second one.
public struct Reach: Equatable, Sendable {
    public var choice: Choice
    /// From left to right, or from bottom to top: 0.5 is the middle of the one there, and 1.5 of the next one.
    public var position: Double
    /// How far the finger went on past the end since the last time. In steps, and less than 0 at the start of the row.
    public var past: Double

    public init(choice: Choice, position: Double, past: Double = 0) {
        self.choice = choice
        self.position = position
        self.past = past
    }
}

/// Goes through a row of things, one after another, as far as the finger moves. Turning around goes back.
///
/// It doesn't matter where the finger comes down: that is always the first one, and the others follow in the
/// direction the finger goes. Past the last one, the row comes along, so that turning around works at once.
/// That makes going back and forth between two a matter of millimeters.
public struct ChooseGesture: PadGesture {
    /// How far it is from one to the next, as a part of the trackpad's width. It gets shorter when there
    /// isn't enough room for all of them on that side of the finger.
    private static let widestStep = 0.1, narrowestStep = 0.04
    /// How far a finger is into the first one when it comes down, seen from the end of it, and the farthest it
    /// gets into the last one. In steps. So the way to the next one is short from both.
    private static let depth = 0.3
    /// How far it has to go past the border between two, so that they don't flicker. In steps.
    private static let give = 0.05
    /// The shortest way to the next one, however short the steps are. Otherwise a finger that only rests could get there.
    private static let shortestWay = 0.025

    /// Where it has to start.
    public var area: PadArea

    private struct Grip {
        var touchID: Int32
        var start: Double
        var count: Int
        var isMoving = false
        /// From when it reached the second one.
        var row: Row?
        var reach: Reach?
    }
    private struct Row {
        /// Where the row starts.
        var origin: Double
        /// Less than 0 if it is reversed.
        var step: Double
        var index = 0

        /// See `ChooseGesture.depth`.
        var depth: Double { min(max(ChooseGesture.depth, shortestWay / abs(step) - give), 0.5) }
    }
    private var grip: Grip?

    public init(area: PadArea) { self.area = area }

    public var touchID: Int32? { grip?.touchID }
    /// Nil until it has gone far enough.
    public var choice: Choice? {
        grip.flatMap { grip in
            grip.row.map { Choice(index: $0.index, count: grip.count, isReversed: $0.step < 0) }
        }
    }

    /// Nil until the finger moves.
    public var reach: Reach? { grip?.reach }

    public var progress: GestureProgress { .choose(choice) }
    public var canBeInterrupted: Bool { !(grip?.isMoving ?? false) }

    /// `level` is how many there are, with the one that is there already, or 0 while that isn't known. Then the finger
    /// can already move, and gets to where it is as soon as it is known.
    public mutating func update(
        touches: [Touch], triggerHeld: Bool, time: Double, level: () -> Double
    ) -> GestureEvent? {
        guard var current = grip else {
            let inside = touches.filter(area.contains)
            guard triggerHeld, inside.count == 1 else { return nil }
            grip = Grip(touchID: inside[0].id, start: area.axis.position(of: inside[0]), count: Int(level()))
            return .began
        }
        // The finger may leave it, up to the edge of the trackpad.
        guard triggerHeld, let touch = touches.first(where: { $0.id == current.touchID }) else {
            grip = nil
            return .ended(wasTap: false)
        }
        defer { grip = current }

        let position = area.axis.position(of: touch)
        if abs(position - current.start) >= Tap.deadZone { current.isMoving = true }
        guard current.isMoving else { return nil }
        if current.count == 0 { current.count = Int(level()) }
        guard current.count > 1 else { return nil }

        // Until it reaches the second one, it can still go either way.
        var row = current.row ?? newRow(from: current.start, towards: position, count: current.count)
        let lowest = 1 - row.depth, highest = Double(current.count - 1) + row.depth
        let place = (position - row.origin) / row.step, inside = min(max(place, lowest), highest)
        if inside != place { row.origin = position - inside * row.step }
        let old = row.index
        if inside < Double(old) - Self.give || inside > Double(old + 1) + Self.give { row.index = Int(inside) }
        let choice = Choice(index: row.index, count: current.count, isReversed: row.step < 0)
        current.reach = reach(choice, at: inside, past: place - inside, depth: row.depth)
        guard row.index > 0 || current.row != nil else { return nil }
        current.row = row
        return row.index == old ? nil : .chose(choice)
    }

    /// The finger only uses a short part of the first one and the last one. That covers the way from their middle.
    private func reach(_ choice: Choice, at place: Double, past: Double, depth: Double) -> Reach {
        let count = Double(choice.count)
        var position = place
        if place < 1 { position = 1 - (1 - place) / depth * 0.5 }
        if place > count - 1 { position = count - 1 + (place - count + 1) / depth * 0.5 }
        return Reach(
            choice: choice, position: choice.isReversed ? count - position : position, past: choice.isReversed ? -past : past)
    }

    private func newRow(from start: Double, towards position: Double, count: Int) -> Row {
        let range = area.axis.usable(of: PadArea(left: 0, right: 1, bottom: 0, top: 1))
        let isReversed = position < start
        let room = isReversed ? start - range.lowerBound : range.upperBound - start
        let length = min(max(room / (Double(count) - 1 + Self.depth), Self.narrowestStep), Self.widestStep)
        var row = Row(origin: start, step: isReversed ? -length : length)
        row.origin -= (1 - row.depth) * row.step
        return row
    }
}
