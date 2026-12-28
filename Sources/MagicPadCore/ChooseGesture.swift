/// Where a finger has got to in a row of things, like apps.
public struct Choice: Equatable, Sendable {
    /// From left to right, or from bottom to top. 0 is what was there before the finger moved.
    public var index: Int
    public var count: Int

    public init(index: Int, count: Int) {
        self.index = index
        self.count = count
    }
}

/// Exactly where a finger is in that row, also between two and before it gets to the second one.
public struct Reach: Equatable, Sendable {
    public var choice: Choice
    /// From left to right, or from bottom to top: 0.5 is the middle of the one there, and 1.5 of the next one.
    public var position: Double
    /// How far the finger went on past the end since the last time. In steps, and less than 0 at the start of the row.
    public var past: Double
    /// How much of the way to the parts the finger has gone, or of the way back from them. 1 is there.
    public var climb: Double

    public init(choice: Choice, position: Double, past: Double = 0, climb: Double = 0) {
        self.choice = choice
        self.position = position
        self.past = past
        self.climb = climb
    }

    /// Whether the finger hasn't gone anywhere yet.
    public var isAtRest: Bool { choice.index == 0 && position == 0.5 && past == 0 && climb == 0 }
}

/// What the chosen thing consists of, like the windows of an app.
public struct Parts: Equatable, Sendable {
    public var count: Int
    /// The one the finger gets to first when it goes to them.
    public var first: Int

    public static let none = Parts(count: 0, first: 0)

    public init(count: Int, first: Int) {
        self.count = count
        self.first = first
    }
}

/// Goes through a row of things, one after another, as far as the finger moves. Turning around goes back.
///
/// It doesn't matter where the finger comes down: that is always the first one, and the row never changes. To the right are
/// the others, and to the left it goes round to the last one and on from there. At the end of either way, the finger can go
/// on without anything happening, and turning around works at once. That makes going back and forth between two a matter of
/// millimeters. Coming back, it also stops at the first one, however far the finger goes. After a pause there, both ways are open again.
///
/// If the one that is chosen has several parts, the finger can go down to them, and goes through those until it comes
/// back up. They stay in their order, so there it matters which way it goes. On an upright control, they are
/// to the side of the trackpad with more room.
///
/// In here, the way to the parts is always up, and `height` is measured in that direction.
///
/// When the finger lifts, all of this stays as it is. The next one goes on from there with steps of the same length, like
/// scrolling, wherever it comes down.
public struct ChooseGesture: PadGesture {
    /// How far it is from one to the next, as a part of the trackpad's width. It gets shorter when there
    /// isn't enough room for all of them in the control on that side of the finger.
    private static let widestStep = 0.1, narrowestStep = 0.03
    /// How far a finger is into the first one when it comes down, seen from the end of it, and the farthest it
    /// gets into the last one. In steps. So the way to the next one is short from both.
    private static let depth = 0.3
    /// How far it has to go past the border between two, so that they don't flicker. In steps.
    private static let give = 0.05
    /// The shortest way to the next one, however short the steps are. Otherwise a finger that only rests could get there.
    private static let shortestWay = 0.025
    /// How far up it is to the parts, and back down again.
    private static let climb = 0.035, descent = 0.028
    /// The least for a finger that is already near the edge of the trackpad.
    private static let shortestClimb = 0.012
    /// How long it has to stay at the first one until it can also go the other way, in seconds.
    private static let pause = 0.25
    /// Fingers don't move in straight lines. After about this far to the side, it doesn't matter any more how high it was.
    private static let memory = 0.06

    /// Where it has to start.
    public var area: PadArea
    /// Those of the one that is chosen now. Keep this up to date before each `update`.
    public var parts = Parts.none
    public var isOpen = false

    private struct Grip {
        /// Nil after it has lifted.
        var touchID: Int32?
        var start: Double
        var count: Int
        /// Where the finger was last, how high, and the height it goes up or down from.
        var last: Double
        var lastHeight: Double
        var height: Double
        var isMoving = false
        /// Whether it goes to the left, or down.
        var isBackwards = false
        /// Since when it has been near `start`, once there is a row.
        var restingSince = 0.0
        /// From when it reached the second one.
        var row: Row?
        var reach: Reach?
        /// While it goes through the parts.
        var partRow: PartRow?
    }
    private struct Row {
        /// Where the row starts.
        var origin: Double
        /// Less than 0 if the finger goes backwards.
        var step: Double
        /// How many steps it is from the first one, whichever way.
        var index = 0

        /// See `ChooseGesture.depth`.
        var depth: Double { min(max(ChooseGesture.depth, shortestWay / abs(step) - give), 0.8) }
    }
    private struct PartRow {
        var origin: Double
        var step: Double
        var index: Int
        var count: Int
        var reach: Reach
    }
    private var grip: Grip?

    public init(area: PadArea) { self.area = area }

    public var touchID: Int32? { grip?.touchID }
    /// Nil until it has gone far enough.
    public var choice: Choice? {
        grip.flatMap { grip in
            grip.row.map { Self.choice($0, of: grip.count) }
        }
    }

    /// Nil until the finger moves, and after it has lifted.
    public var reach: Reach? { touchID == nil ? nil : grip?.reach }
    /// Where a finger is that hasn't moved yet, if there are this many: in the middle of the first one.
    public func rest(count: Int) -> Reach? {
        guard touchID != nil, grip?.isMoving == false, count > 0 else { return nil }
        return Reach(choice: Choice(index: 0, count: count), position: 0.5)
    }
    /// Where it is among the parts, or nil if it isn't up there.
    public var partReach: Reach? { touchID == nil ? nil : grip?.partRow?.reach }

    public var progress: GestureProgress { .choose(choice) }
    public var canBeInterrupted: Bool { !(grip?.isMoving ?? false) }

    /// `level` is how many there are, with the one that is there already, or 0 while that isn't known. Then the finger
    /// can already move, and gets to where it is as soon as it is known.
    public mutating func update(
        touches: [Touch], triggerHeld: Bool, time: Double, level: () -> Double
    ) -> GestureEvent? {
        guard triggerHeld else {
            defer { (grip, isOpen) = (nil, false) }
            return grip == nil ? nil : .ended
        }
        guard var current = grip, current.touchID != nil else {
            guard let touch = newFinger(in: touches, triggerHeld: triggerHeld) else { return nil }
            let position = area.axis.position(of: touch), height = height(of: touch)
            var new = grip ?? Grip(start: position, count: Int(level()), last: position, lastHeight: height, height: height)
            new.touchID = touch.id
            goOn(&new, at: position, height)
            grip = new
            return .began
        }
        // The finger may leave it, up to the edge of the trackpad.
        guard let touch = touches.first(where: { $0.id == current.touchID }) else {
            letGo(&current)
            grip = isOpen ? current : nil
            return .lifted(wasTap: false)
        }
        defer { grip = current }

        let position = area.axis.position(of: touch), height = height(of: touch)
        let sideways = position - current.last, upwards = height - current.lastHeight
        current.last = position
        current.lastHeight = height
        current.height += (height - current.height) * min(abs(sideways) / Self.memory, 1)

        if var parts = current.partRow {
            current.height = max(current.height, height)
            let fall = current.height - height
            if max(abs(position - current.start), fall) >= Tap.deadZone { current.isMoving = true }
            guard fall < Self.descent else {
                current.partRow = nil
                current.height = height
                comeDown(&current, at: position)
                return nil
            }
            // On the way down, it stays with the one it has.
            if -upwards > abs(sideways) { parts.origin += sideways * fall / Self.descent }
            defer { current.partRow = parts }
            let event = move(&parts, to: position)
            parts.reach.climb = fall / Self.descent
            return event
        }

        current.height = min(current.height, height)
        let rise = height - current.height, climb = climb(from: current.height)
        let canClimb = parts.count > 1
        if abs(position - current.start) >= Tap.deadZone || canClimb && rise >= min(Tap.deadZone, climb) { current.isMoving = true }
        guard current.isMoving else { return nil }
        isOpen = true
        if current.count == 0 { current.count = Int(level()) }
        guard current.count > 0 else { return nil }
        if canClimb {
            // The same on the way up.
            let held = upwards > abs(sideways) ? sideways * min(rise / climb, 1) : 0
            current.row?.origin += held
            if current.row == nil { current.start += held }
            if rise >= climb {
                current.height = height
                goUp(&current, at: position)
                return current.partRow.map { .chosePart(Choice(index: $0.index, count: $0.count)) }
            }
        }
        guard current.count > 1 else {
            if canClimb { current.reach = Reach(choice: Choice(index: 0, count: 1), position: 0.5, climb: rise / climb) }
            return nil
        }

        // Until it leaves the first one, it can still go either way.
        let hasLeft = abs(position - current.start) >= Tap.deadZone / 2, isBackwards = position < current.start
        if let row = current.row {
            if row.index != 0 || hasLeft {
                if row.index == 0, isBackwards != (row.step < 0), time - current.restingSince >= Self.pause {
                    current.row = newRow(from: current.start, isBackwards: isBackwards, count: current.count)
                }
                current.start = position
                current.restingSince = time
            }
        } else if hasLeft {
            current.isBackwards = isBackwards
        }
        var row = current.row ?? newRow(from: current.start, isBackwards: current.isBackwards, count: current.count)
        let lowest = 1 - row.depth, highest = Double(current.count - 1) + row.depth
        let place = (position - row.origin) / row.step, inside = min(max(place, lowest), highest)
        if inside != place { row.origin = position - inside * row.step }
        let old = row.index
        if inside < Double(old) - Self.give || inside > Double(old + 1) + Self.give { row.index = Int(inside) }
        let choice = Self.choice(row, of: current.count)
        current.reach = reach(row, of: current.count, at: inside, past: place - inside)
        if canClimb, row.index == old { current.reach?.climb = max(rise / climb, 0) }
        guard row.index > 0 || current.row != nil else { return nil }
        current.row = row
        return row.index == old ? nil : .chose(choice)
    }

    /// Backwards, the last one comes right after the first.
    private static func choice(_ row: Row, of count: Int) -> Choice {
        Choice(index: row.step < 0 ? (count - row.index) % count : row.index, count: count)
    }

    /// The finger only uses a short part of the first one and of the one at the end of its way. That covers the way from their middle.
    private func reach(_ row: Row, of number: Int, at place: Double, past: Double) -> Reach {
        let count = Double(number), choice = Self.choice(row, of: number)
        var position = place
        if place < 1 { position = 1 - (1 - place) / row.depth * 0.5 }
        if place > count - 1 { position = count - 1 + (place - count + 1) / row.depth * 0.5 }
        guard row.step < 0 else { return Reach(choice: choice, position: position, past: past) }
        return Reach(choice: choice, position: (row.index == 0 ? 1 : count + 1) - position, past: -past)
    }

    private func newRow(from start: Double, isBackwards: Bool, count: Int) -> Row {
        let length = step(from: start, isBackwards: isBackwards, count: Double(count) - 1 + Self.depth)
        var row = Row(origin: start, step: isBackwards ? -length : length)
        row.origin -= (1 - row.depth) * row.step
        return row
    }

    /// How long the steps are, so that this many fit in the control on that side of the finger. If the finger came down near
    /// that end, they are as long as if it had come down in the middle, as far as the trackpad allows.
    private func step(from position: Double, isBackwards: Bool, count: Double) -> Double {
        func room(in area: PadArea) -> Double {
            let range = self.area.axis.usable(of: area)
            return isBackwards ? position - range.lowerBound : range.upperBound - position
        }
        let own = area.axis.usable(of: area)
        let length = min(
            max(room(in: area), (own.upperBound - own.lowerBound) / 2),
            room(in: PadArea(left: 0, right: 1, bottom: 0, top: 1)))
        return min(max(length / max(count, 0.5), Self.narrowestStep), Self.widestStep)
    }

    // MARK: From one finger to the next

    /// What is chosen stays, and the finger doesn't pull at it any more.
    private func letGo(_ grip: inout Grip) {
        grip.touchID = nil
        grip.isMoving = false
        func rest(_ reach: Reach) -> Reach { Reach(choice: reach.choice, position: Double(reach.choice.index) + 0.5) }
        grip.reach = grip.reach.map(rest)
        if let reach = grip.partRow?.reach { grip.partRow?.reach = rest(reach) }
    }

    /// Another finger holds the same place, among the parts too.
    private func goOn(_ grip: inout Grip, at position: Double, _ height: Double) {
        grip.start = position
        grip.last = position
        grip.lastHeight = height
        grip.height = height
        // At the first one, it can go either way again.
        grip.row = grip.row.flatMap { $0.index == 0 ? nil : hold($0, at: position, count: grip.count) }
        if let parts = grip.partRow { grip.partRow?.origin = position - (Double(parts.index) + 0.5) * parts.step }
    }

    /// Moves the row so that the finger is on what is chosen there.
    private func hold(_ row: Row, at position: Double, count: Int) -> Row {
        let last = count - 1
        let place = row.index == 0 ? 1 - row.depth : row.index == last ? Double(last) + row.depth : Double(row.index) + 0.5
        var row = row
        row.origin = position - place * row.step
        return row
    }

    // MARK: Up to the parts and down again

    /// How far a finger is from the edge across from the parts, in the same measure as its position. The parts are below the row.
    private func height(of touch: Touch) -> Double {
        let position = area.axis.other.position(of: touch)
        return area.axis == .across ? top - position : area.left + area.right > 1 ? 1 - position : position
    }

    private var top: Double { area.axis == .across ? 1 / PadAxis.proportion : 1 }

    /// Shorter where the finger would run into the edge of the trackpad.
    private func climb(from height: Double) -> Double {
        return min(max((top - 0.02 - height) * 0.6, Self.shortestClimb), Self.climb)
    }

    private func goUp(_ grip: inout Grip, at position: Double) {
        let index = min(max(parts.first, 0), parts.count - 1)
        // Whichever side has less room for those that are there.
        let length = min(
            step(from: position, isBackwards: true, count: Double(index)),
            step(from: position, isBackwards: false, count: Double(parts.count - 1 - index)))
        let place = Double(index) + 0.5
        grip.partRow = PartRow(
            origin: position - place * length, step: length, index: index, count: parts.count,
            reach: Reach(choice: Choice(index: index, count: parts.count), position: place))
        // What it came from waits right below it.
        let choice = grip.row.map { Self.choice($0, of: grip.count) } ?? Choice(index: 0, count: grip.count)
        grip.reach = Reach(choice: choice, position: Double(choice.index) + 0.5)
    }

    private func move(_ parts: inout PartRow, to position: Double) -> GestureEvent? {
        let place = (position - parts.origin) / parts.step, inside = min(max(place, 0.5), Double(parts.count) - 0.5)
        if inside != place { parts.origin = position - inside * parts.step }
        let old = parts.index
        if inside < Double(old) - Self.give || inside > Double(old + 1) + Self.give { parts.index = Int(inside) }
        let choice = Choice(index: parts.index, count: parts.count)
        parts.reach = Reach(choice: choice, position: inside, past: place - inside)
        return parts.index == old ? nil : .chosePart(choice)
    }

    /// The row goes on from the one that is chosen, wherever the finger is by now.
    private func comeDown(_ grip: inout Grip, at position: Double) {
        grip.start = position
        guard var row = grip.row else { return }
        let isBackwards = row.step < 0, last = grip.count - 1
        let length = min(
            step(from: position, isBackwards: isBackwards, count: Double(last - row.index)),
            step(from: position, isBackwards: !isBackwards, count: Double(row.index)))
        row.step = isBackwards ? -length : length
        grip.row = hold(row, at: position, count: grip.count)
    }
}
