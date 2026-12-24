/// Which way to go in the songs that are playing.
public enum Skip: Equatable, Sendable {
    case next, previous
}

/// Turns a swipe in the song area into a skip: from left to right is the next song, and from right to
/// left the previous one.
public struct SongStrip {
    public enum Event: Equatable {
        /// A finger touched the area. Nothing has been skipped yet.
        case began
        case skipped(Skip)
        case ended
    }

    /// How far the finger has to go, as a part of the trackpad's width. In a narrow area, a third of its
    /// width is enough.
    private var swipeDistance: Double { min(0.1, (area.right - area.left) / 3) }

    /// Where a swipe has to start.
    public var area = PadArea.standardSongs

    private struct Grip {
        var touch: Touch
        var skip: Skip?
    }
    private var grip: Grip?

    public init() {}

    public var isActive: Bool { grip != nil }

    /// The finger on the area, and what it has skipped to.
    public var touchID: Int32? { grip?.touch.id }
    public var skip: Skip? { grip?.skip }

    /// Feed every trackpad frame through here.
    public mutating func update(touches: [Touch], triggerHeld: Bool) -> Event? {
        guard let start = grip?.touch else {
            let inArea = touches.filter(area.contains)
            guard triggerHeld, inArea.count == 1 else { return nil }
            grip = Grip(touch: inArea[0])
            return .began
        }

        // Once it has started, the finger may leave the area.
        guard triggerHeld, let touch = touches.first(where: { $0.id == start.id }) else {
            return cancel()
        }

        // One swipe skips one song, however long it is. It counts right away, without waiting for the
        // finger to lift.
        let distance = touch.x - start.x
        guard skip == nil, abs(distance) >= swipeDistance, abs(distance) > abs(touch.y - start.y)
        else { return nil }
        let skip = distance > 0 ? Skip.next : .previous
        grip?.skip = skip
        return .skipped(skip)
    }

    /// Lets go of the finger, for example because the trackpad stopped reporting.
    public mutating func cancel() -> Event? {
        guard grip != nil else { return nil }
        grip = nil
        return .ended
    }
}
