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

/// A way to use a control with a finger. Controls share these: the volume and the brightness are both a
/// `SlideGesture`. A new one needs a type like that and a case in `GestureKind`.
public protocol PadGesture: Sendable {
    /// Where it has to start.
    var area: PadArea { get }
    /// The finger that uses the control. Nil also while it stays open without one.
    var touchID: Int32? { get }
    /// Whether it stays when the finger lifts, because it has done or shown something. Then the next finger goes on from
    /// there, wherever it comes down.
    var isOpen: Bool { get set }
    var progress: GestureProgress { get }
    /// Whether a finger on another control may take over now.
    var canBeInterrupted: Bool { get }

    /// Feed every trackpad frame through here. `time` is in seconds, and `level` is only read when a
    /// finger takes hold. For a row of things it is how many there are.
    ///
    /// Without `triggerHeld` it is over, also if no finger is there. What should only happen then, like choosing from a list,
    /// has its own event for that. Otherwise this may return nil, and the board says `ended`.
    mutating func update(touches: [Touch], triggerHeld: Bool, time: Double, level: () -> Double) -> GestureEvent?
}

extension PadGesture {
    /// The finger that takes hold now, if it is the only one.
    func newFinger(in touches: [Touch], triggerHeld: Bool) -> Touch? {
        let inside = isOpen ? touches : touches.filter(area.contains)
        return triggerHeld && inside.count == 1 ? inside[0] : nil
    }
}

public enum GestureEvent: Equatable, Sendable {
    /// A finger took hold of the control, for the first time or once more. Nothing has changed yet.
    case began
    case changed(Double)
    case skipped(Skip)
    case chose(Choice)
    /// One of the parts of what is chosen, like a window of an app.
    case chosePart(Choice)
    /// The finger lifted and did this to a list, which stays open, or the key was let go and it is over.
    case finished(ListAction)
    /// The finger lifted, but the control stays open for the next one. `wasTap` is true when it touched briefly without moving.
    case lifted(wasTap: Bool)
    /// The key was let go, or the finger lifted without having done anything.
    case ended
}

/// What a gesture has done so far.
public enum GestureProgress: Equatable, Sendable {
    case slide(level: Double)
    /// Nil until it has gone far enough.
    case swipe(Skip?)
    case choose(Choice?)
    case list(ListPlace?)
    case press
}

/// The gestures there are.
public enum GestureKind: Equatable, Sendable {
    /// Changes a level.
    case slide
    /// Goes to the next or previous one.
    case swipe
    /// Goes through a row of things.
    case choose
    /// Goes through a long list, where things can also be moved and thrown away.
    case list
    /// Does one thing, for a tap or a press.
    case press

    func make(in area: PadArea, jumpsToFinger: Bool) -> any PadGesture {
        switch self {
        case .slide: return SlideGesture(area: area, jumpsToFinger: jumpsToFinger)
        case .swipe: return SwipeGesture(area: area)
        case .choose: return ChooseGesture(area: area)
        case .list: return ListGesture(area: area)
        case .press: return PressGesture(area: area)
        }
    }
}

/// A touch without movement, as part of a gesture.
enum Tap {
    /// Movement ignored after touching down, so resting a finger changes nothing.
    static let deadZone = 0.015
    /// The longest touch, in seconds, that still counts as a tap.
    static let limit = 0.3
}
