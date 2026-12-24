/// One finger on the trackpad. `x` and `y` run 0...1 from the bottom-left corner.
public struct Touch: Equatable, Sendable {
    public var id: Int32
    public var x: Double
    public var y: Double

    public init(id: Int32, x: Double, y: Double) {
        self.id = id
        self.x = x
        self.y = y
    }
}

/// Turns finger movement in the volume area into a volume level.
public struct VolumeStrip {
    public enum Event: Equatable {
        /// A finger took hold of the strip. The volume has not changed yet.
        case began
        case changed(Double)
        /// `wasTap` is true when the finger touched briefly without sliding.
        case ended(wasTap: Bool)
    }

    /// Movement ignored after touching down, so resting a finger changes nothing.
    static let deadZone = 0.015
    /// The longest touch, in seconds, that still counts as a tap.
    static let tapLimit = 0.3

    /// Where a slide has to start. Its full width covers the full volume range.
    public var area = PadArea.standardVolume

    /// Where the full volume range fits. A finger's center cannot reach the trackpad's physical
    /// edges, so the range stops a little short of them.
    private var usableX: ClosedRange<Double> { max(area.left, 0.05)...min(area.right, 0.95) }

    /// false: the volume moves by as much as the finger does, starting from the current volume.
    /// true: the volume jumps to the finger, left end 0% and right end 100%.
    public var jumpsToFinger = false

    private struct Grip {
        var touchID: Int32
        var lastX: Double
        var level: Double
        var startTime: Double
        var isMoving = false
    }
    private var grip: Grip?

    public init() {}

    public var isActive: Bool { grip != nil }

    /// The finger holding the strip, and the level it has reached.
    public var touchID: Int32? { grip?.touchID }
    public var level: Double? { grip?.level }

    /// Whether the finger has started to slide, rather than just touching.
    public var isMoving: Bool { grip?.isMoving ?? false }

    /// Feed every trackpad frame through here. `time` is in seconds, and `volume` is only read
    /// when a finger takes hold.
    public mutating func update(
        touches: [Touch], triggerHeld: Bool, time: Double, volume: () -> Double
    ) -> Event? {
        guard var current = grip else {
            let inStrip = touches.filter(area.contains)
            guard triggerHeld, inStrip.count == 1 else { return nil }
            grip = Grip(
                touchID: inStrip[0].id, lastX: inStrip[0].x, level: volume(), startTime: time)
            return .began
        }

        // Once held, the finger may drift out of the strip, like dragging a slider with a mouse.
        guard triggerHeld, let touch = touches.first(where: { $0.id == current.touchID }) else {
            grip = nil
            let isBrief = time - current.startTime <= Self.tapLimit
            return .ended(wasTap: triggerHeld && isBrief && !current.isMoving)
        }

        let previousLevel = current.level
        if !current.isMoving {
            // When jumping, resting on a spot also counts, once it is too long to be a tap.
            let hasRested = jumpsToFinger && time - current.startTime > Self.tapLimit
            let distance = touch.x - current.lastX
            guard abs(distance) >= Self.deadZone || hasRested else { return nil }
            current.isMoving = true
            // What goes beyond the dead zone counts right away, so the volume starts without a delay
            // and without a jump.
            current.lastX += min(max(distance, -Self.deadZone), Self.deadZone)
        }
        let range = usableX
        let width = range.upperBound - range.lowerBound
        let target = jumpsToFinger
            ? (touch.x - range.lowerBound) / width
            : current.level + (touch.x - current.lastX) / width
        current.level = min(max(target, 0), 1)
        current.lastX = touch.x
        grip = current
        return current.level == previousLevel ? nil : .changed(current.level)
    }

    /// Lets go of the strip, for example because the trackpad stopped reporting.
    public mutating func cancel() -> Event? {
        guard grip != nil else { return nil }
        grip = nil
        return .ended(wasTap: false)
    }
}
