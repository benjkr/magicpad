/// Where a finger is in a long list, like the songs that come next, and what it does there.
public struct ListPlace: Equatable, Sendable {
    public enum Hold: Equatable, Sendable {
        case nothing
        /// It took out the thing that was at this place, and carries it.
        case moving(from: Int)
        /// It pushes the thing out of the list. At 1, lifting the finger throws it away.
        case removing(Double)
        /// Something was moved or thrown away here. Until a finger moves again, nothing is chosen.
        case done
    }

    /// 0 is what is there already, like the song that is playing.
    public var index: Int
    public var count: Int
    /// The same, also between two.
    public var position: Double
    public var hold: Hold

    public init(index: Int, count: Int, position: Double, hold: Hold = .nothing) {
        self.index = index
        self.count = count
        self.position = position
        self.hold = hold
    }
}

/// What a finger did to a list.
public enum ListAction: Equatable, Sendable {
    case choose(Int)
    case move(from: Int, to: Int)
    case remove(Int)
}

/// Goes down a long list and back up. Letting go of the key chooses the thing where it is. When only the finger lifts, the next one
/// goes on from there, wherever it comes down.
///
/// At the lower edge of the trackpad the list rolls on by itself, and at the upper edge back, so its length doesn't matter. To
/// the right, the finger takes a thing out and moves it. To the left, it throws it away. That happens when it lifts.
///
/// All lengths are parts of the trackpad's width.
public struct ListGesture: PadGesture {
    /// From one to the next.
    private static let step = 0.044
    /// How far it has to go past the border between two, so that they don't flicker. In steps.
    private static let give = 0.05
    /// How far it is to the right until a thing comes out.
    private static let takeOut = 0.06
    /// To the left, the first bit doesn't count. Then this is the way until it is thrown away.
    private static let slack = 0.025, throwAway = 0.075
    /// Pushed less than this, it is still chosen. From the second one on, it is thrown away. In between, nothing happens.
    private static let slip = 0.35, isOut = 0.9
    /// Fingers don't move in straight lines. After about this far up or down, it doesn't matter any more how far to the side it was.
    private static let memory = 0.04
    /// Where the list rolls by itself: this far from the edges, and faster closer to them.
    private static let edge = 0.085, ramp = 0.04, turn = 0.006
    /// In things a second. It gets faster if the finger stays there.
    private static let slowest = 6.0, fastest = 16.0, speedUp = 4.0

    /// Where it has to start.
    public var area: PadArea
    public var isOpen = false

    private struct Grip {
        /// Nil after it has lifted.
        var touchID: Int32?
        /// Where the finger came down.
        var start: Double
        /// Where the list starts. It moves along when the finger goes past the end, so that turning around works at once.
        var origin: Double
        /// Where the finger was last, and to the side of which it goes left or right.
        var last: Double
        var side: Double
        var time: Double
        var count: Int
        var isMoving = false
        /// For how long it has been rolling, and how close to the edge the finger was meanwhile.
        var rolling = 0.0
        var closest = 0.0
        var place: ListPlace?
    }
    private var grip: Grip?

    public init(area: PadArea) { self.area = area }

    public var touchID: Int32? { grip?.touchID }
    /// Nil until the finger moves, or while it isn't known how many things there are.
    public var place: ListPlace? { grip?.place }
    public var progress: GestureProgress { .list(place) }
    public var canBeInterrupted: Bool { !(grip?.isMoving ?? false) }

    /// `level` is how many there are, with the one that is there already, or 0 while that isn't known. It is asked again until
    /// a finger moves and there are any.
    public mutating func update(
        touches: [Touch], triggerHeld: Bool, time: Double, level: () -> Double
    ) -> GestureEvent? {
        guard triggerHeld else {
            defer { (grip, isOpen) = (nil, false) }
            return grip?.place.flatMap(Self.action).map { .finished($0) }
        }
        guard var current = grip, current.touchID != nil else {
            guard let touch = newFinger(in: touches, triggerHeld: triggerHeld) else { return nil }
            let height = PadAxis.upright.position(of: touch)
            var new = Grip(
                touchID: touch.id, start: height, origin: height, last: height, side: touch.x, time: time, count: Int(level()))
            if let place = grip?.place {
                // It holds the same place.
                (new.place, new.count) = (place, place.count)
                new.origin += Double(place.index) * Self.step
            }
            grip = new
            return .began
        }
        // The finger may leave it, up to the edge of the trackpad.
        guard let touch = touches.first(where: { $0.id == current.touchID }) else {
            let action = letGo(&current)
            grip = isOpen ? current : nil
            return action.map { .finished($0) } ?? .lifted(wasTap: false)
        }
        defer { grip = current }

        let height = PadAxis.upright.position(of: touch), down = current.last - height
        let passed = min(max(time - current.time, 0), 0.05)
        current.last = height
        current.time = time
        if current.place == nil { current.count = Int(level()) }
        if max(abs(height - current.start), abs(touch.x - current.side)) >= Tap.deadZone { current.isMoving = true }
        guard current.isMoving, current.count > 0 else { return nil }
        isOpen = true

        let last = Double(current.count - 1), old = current.place ?? ListPlace(index: 0, count: current.count, position: 0)
        var hold = old.hold
        if case .moving = hold {} else {
            let share = min(max((current.side - touch.x - Self.slack) / Self.throwAway, 0), 1)
            if old.index > 0, share > Self.slip {
                // Up and down doesn't count meanwhile.
                current.origin -= down
                current.place = ListPlace(index: old.index, count: current.count, position: old.position, hold: .removing(share))
                return nil
            }
            current.side += (touch.x - current.side) * min(abs(down) / Self.memory, 1)
            let isOut = old.index > 0 && touch.x - current.side >= Self.takeOut
            hold = isOut ? .moving(from: old.index) : old.index > 0 && share > 0 ? .removing(share) : .nothing
        }

        // A finger that came down near an edge has to go a little closer to it.
        let top = 1 / PadAxis.proportion
        let low = min(Self.edge, current.start - 0.03) - height, high = height - max(top - Self.edge, current.start + 0.03)
        let near = max(low, high, 0)
        current.closest = near > 0 ? max(current.closest, near) : 0
        // It stops when the finger turns around, and not only when it has left the edge.
        let roll = near < current.closest - Self.turn ? 0 : min(near / Self.ramp, 1)
        current.rolling = roll > 0 ? current.rolling + passed : 0
        let speed = min(Self.slowest + Self.speedUp * current.rolling, Self.fastest) * roll
        current.origin += (low > high ? 1 : -1) * speed * passed * Self.step

        let way = (current.origin - height) / Self.step, position = min(max(way, 0), last)
        if way != position { current.origin = height + position * Self.step }
        var index = min(old.index, current.count - 1)
        if abs(position - Double(index)) > 0.5 + Self.give { index = Int(position.rounded()) }
        if case .moving = hold { index = max(index, 1) }
        current.place = ListPlace(index: index, count: current.count, position: position, hold: hold)
        return nil
    }

    /// The finger lifted. What it held has its place now, or is gone.
    private func letGo(_ grip: inout Grip) -> ListAction? {
        grip.touchID = nil
        grip.isMoving = false
        guard var place = grip.place else { return nil }
        var action: ListAction?
        if place.hold != .nothing {
            action = Self.action(place)
            // Barely pushed isn't meant to be anything.
            if case .choose = action { action = nil } else { place.hold = .done }
            if case .remove = action {
                place.count -= 1
                place.index = min(place.index, place.count - 1)
            }
            if case .removing = place.hold { place.hold = .nothing }
        }
        place.position = Double(place.index)
        (grip.place, grip.count) = (place, place.count)
        return action
    }

    private static func action(_ place: ListPlace) -> ListAction? {
        switch place.hold {
        case .done: return nil
        case .moving(let from): return from == place.index ? nil : .move(from: from, to: place.index)
        case .removing(let share) where share >= isOut: return .remove(place.index)
        case .removing(let share) where share > slip: return nil
        default: return place.index > 0 ? .choose(place.index) : nil
        }
    }
}
