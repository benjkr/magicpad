/// Which way a swipe goes in a row of things, like songs.
public enum Skip: Equatable, Sendable {
    case next, previous
}

/// Turns a swipe on a control into a step: from left to right is next, and from right to left previous. On
/// an upright one, up is next and down is previous.
public struct SwipeGesture: PadGesture {
    /// How far the finger has to go, as a part of the trackpad's width. On a narrow one, a third of its
    /// length is enough.
    private var swipeDistance: Double { min(0.1, axis.length(of: area) / 3) }

    /// Where a swipe has to start.
    public var area: PadArea
    public var isOpen = false

    private struct Grip {
        var touch: Touch
        var skip: Skip?
    }
    private var grip: Grip?

    public init(area: PadArea = .standardSongs) {
        self.area = area
    }

    /// The finger on it, and what it has skipped to.
    public var touchID: Int32? { grip?.touch.id }
    public var skip: Skip? { grip?.skip }

    public var progress: GestureProgress { .swipe(skip) }
    public var canBeInterrupted: Bool { true }

    private var axis: PadAxis { area.axis }

    public mutating func update(
        touches: [Touch], triggerHeld: Bool, time: Double, level: () -> Double
    ) -> GestureEvent? {
        guard let start = grip?.touch else {
            guard let touch = newFinger(in: touches, triggerHeld: triggerHeld) else { return nil }
            grip = Grip(touch: touch)
            return .began
        }

        // Once it has started, the finger may leave it.
        guard triggerHeld else {
            grip = nil
            isOpen = false
            return .ended
        }
        guard let touch = touches.first(where: { $0.id == start.id }) else {
            grip = nil
            return .lifted(wasTap: false)
        }

        // One swipe skips once, however long it is. It counts right away, without waiting for the
        // finger to lift.
        let distance = axis.position(of: touch) - axis.position(of: start)
        let sideways = axis.other.position(of: touch) - axis.other.position(of: start)
        guard skip == nil, abs(distance) >= swipeDistance, abs(distance) > abs(sideways) else { return nil }
        let skip = distance > 0 ? Skip.next : .previous
        grip?.skip = skip
        isOpen = true
        return .skipped(skip)
    }
}
