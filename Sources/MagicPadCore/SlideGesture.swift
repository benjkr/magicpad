/// Turns finger movement on a control into a level, like the volume. Without movement, it may be a tap.
public struct SlideGesture: PadGesture {
    /// Where a slide has to start. Its full length covers the full range. On an upright
    /// one, up is more, and otherwise right.
    public var area: PadArea

    /// false: the level moves by as much as the finger does, starting from the current level.
    /// true: the level jumps to the finger, one end 0% and the other end 100%.
    public var jumpsToFinger: Bool
    public var isOpen = false

    /// The shortest way through the full range, as a part of the trackpad's width. On a low control that was turned
    /// upright, the finger goes on past its end, or else a tiny movement would change a lot.
    private static let shortestWay = 0.15

    private struct Grip {
        var touchID: Int32
        var last: Double
        var level: Double
        var startTime: Double
        /// Not for a finger that goes on from outside: there is no level where it is.
        var jumps: Bool
        var isMoving = false
    }
    private var grip: Grip?

    public init(area: PadArea = .standardVolume, jumpsToFinger: Bool = false) {
        self.area = area
        self.jumpsToFinger = jumpsToFinger
    }

    /// The finger holding the slider, and the level it has reached.
    public var touchID: Int32? { grip?.touchID }
    public var level: Double? { grip?.level }

    public var progress: GestureProgress { .slide(level: level ?? 0) }

    /// A finger that slides goes before one that touches something else.
    public var canBeInterrupted: Bool { !(grip?.isMoving ?? false) }

    private var axis: PadAxis { area.axis }

    public mutating func update(
        touches: [Touch], triggerHeld: Bool, time: Double, level: () -> Double
    ) -> GestureEvent? {
        guard var current = grip else {
            guard let touch = newFinger(in: touches, triggerHeld: triggerHeld) else { return nil }
            grip = Grip(
                touchID: touch.id, last: axis.position(of: touch), level: level(), startTime: time,
                jumps: jumpsToFinger && area.contains(touch))
            return .began
        }

        // Once held, the finger may drift out of it, like dragging a slider with a mouse.
        guard triggerHeld else {
            grip = nil
            isOpen = false
            return .ended
        }
        guard let touch = touches.first(where: { $0.id == current.touchID }) else {
            grip = nil
            let isBrief = time - current.startTime <= Tap.limit
            return .lifted(wasTap: isBrief && !current.isMoving)
        }

        let previousLevel = current.level
        let position = axis.position(of: touch)
        if !current.isMoving {
            // When jumping, resting on a spot also counts, once it is too long to be a tap.
            let hasRested = current.jumps && time - current.startTime > Tap.limit
            let distance = position - current.last
            guard abs(distance) >= Tap.deadZone || hasRested else { return nil }
            current.isMoving = true
            isOpen = true
            // What goes beyond the dead zone counts right away, so the level starts without a delay
            // and without a jump.
            current.last += min(max(distance, -Tap.deadZone), Tap.deadZone)
        }
        let range = axis.usable(of: area)
        let length = range.upperBound - range.lowerBound
        let target = current.jumps
            ? (position - range.lowerBound) / length
            : current.level + (position - current.last) / max(length, Self.shortestWay)
        current.level = min(max(target, 0), 1)
        current.last = position
        grip = current
        return current.level == previousLevel ? nil : .changed(current.level)
    }
}
