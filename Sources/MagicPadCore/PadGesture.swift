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
    /// The finger that uses the control.
    var touchID: Int32? { get }
    var progress: GestureProgress { get }
    /// Whether a finger on another control may take over now.
    var canBeInterrupted: Bool { get }

    /// Feed every trackpad frame through here. `time` is in seconds, and `level` is only read when a
    /// finger takes hold. For a row of things it is how many there are.
    mutating func update(touches: [Touch], triggerHeld: Bool, time: Double, level: () -> Double) -> GestureEvent?
}

public enum GestureEvent: Equatable, Sendable {
    /// A finger took hold of the control. Nothing has changed yet.
    case began
    case changed(Double)
    case skipped(Skip)
    case chose(Choice)
    /// One of the parts of what is chosen, like a window of an app.
    case chosePart(Choice)
    /// `wasTap` is true when the finger touched briefly without moving.
    case ended(wasTap: Bool)
}

/// What a gesture has done so far.
public enum GestureProgress: Equatable, Sendable {
    case slide(level: Double)
    /// Nil until it has gone far enough.
    case swipe(Skip?)
    case choose(Choice?)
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
    /// Does one thing, for a tap or a press.
    case press

    func make(in area: PadArea, jumpsToFinger: Bool) -> any PadGesture {
        switch self {
        case .slide: return SlideGesture(area: area, jumpsToFinger: jumpsToFinger)
        case .swipe: return SwipeGesture(area: area)
        case .choose: return ChooseGesture(area: area)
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
