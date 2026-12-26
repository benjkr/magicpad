/// All controls on the trackpad. Finds out which one a finger uses, and what it does there.
///
/// Only one is used at a time. The highest finger goes first, because fingers reach up while a palm or
/// thumb rests at the bottom: it takes over from one that rests on another control further down.
public struct ControlBoard {
    public struct Event: Equatable {
        public var kind: ControlKind
        public var gesture: GestureEvent

        init(_ kind: ControlKind, _ gesture: GestureEvent) {
            self.kind = kind
            self.gesture = gesture
        }
    }

    /// Changing them doesn't affect what a finger is doing right now.
    public var controls: [Control]
    /// See `SlideGesture`. For all sliders.
    public var jumpsToFinger = false

    /// When each finger came down. Those that were there while another one used a control can't tap any more.
    private var downSince: [Int32: Double] = [:]
    private var active: (control: Control, gesture: any PadGesture)?

    public init(_ controls: [Control] = Control.standard) {
        self.controls = controls
    }

    /// The control that is used right now, by which finger, and what that has done so far.
    public var kind: ControlKind? { active?.control.kind }
    public var touchID: Int32? { active?.gesture.touchID }
    public var progress: GestureProgress? { active?.gesture.progress }
    /// Only for controls that go through a row of things.
    public var reach: Reach? { (active?.gesture as? ChooseGesture)?.reach }
    /// Where a finger rests that can go through this many things, until it moves.
    public func rest(count: Int) -> Reach? { (active?.gesture as? ChooseGesture)?.rest(count: count) }
    /// The same among the parts of what is chosen, if the finger went up to them.
    public var partReach: Reach? { (active?.gesture as? ChooseGesture)?.partReach }

    /// Whether a finger slides, rather than just touching.
    public var isMoving: Bool { active.map { !$0.gesture.canBeInterrupted } ?? false }

    /// Feed every trackpad frame through here. `time` is in seconds. `begin` is called right when a finger
    /// takes hold of a control, and returns its level, if it has one. `count` says how many things there are to
    /// choose from, or 0 while that isn't known yet. Then it is asked again. `parts` says what the one with this
    /// number consists of.
    public mutating func update(
        touches: [Touch], triggerHeld: Bool, time: Double, begin: (ControlKind) -> Double, count: () -> Int = { 0 },
        parts: (Int) -> Parts = { _ in .none }
    ) -> Event? {
        let start = touchID.flatMap { downSince[$0] } ?? time
        downSince = Dictionary(touches.map { ($0.id, downSince[$0.id] ?? time) }, uniquingKeysWith: { $1 })
        defer { for id in downSince.keys where touchID != nil && id != touchID { downSince[id] = -.infinity } }
        var touches = touches
        if triggerHeld, !isMoving, let (control, touch) = grip(in: touches) {
            active = (control, control.kind.gesture.make(in: control.area, jumpsToFinger: jumpsToFinger))
            touches = [touch]
        }
        guard case (let control, var gesture)? = active else { return nil }
        let kind = control.kind
        // Not every gesture asks for a level.
        if gesture.touchID == nil {
            let level = begin(kind)
            _ = gesture.update(touches: touches, triggerHeld: triggerHeld, time: time) { level }
            active = (control, gesture)
            return Event(kind, .began)
        }
        if var choosing = gesture as? ChooseGesture {
            choosing.parts = parts(choosing.choice?.index ?? 0)
            gesture = choosing
        }
        var event = gesture.update(touches: touches, triggerHeld: triggerHeld, time: time) { Double(count()) }
        active = gesture.touchID == nil ? nil : (control, gesture)
        if case .ended(wasTap: true) = event, !kind.canPress || time - start > Tap.limit { event = .ended(wasTap: false) }
        return event.map { Event(kind, $0) }
    }

    /// The finger that takes hold of a control now, if any.
    private func grip(in touches: [Touch]) -> (Control, Touch)? {
        // A finger that already uses a control stays with that one.
        let own = touches.first { $0.id == touchID }
        if active != nil, own == nil { return nil }
        let free = touches.filter { $0.id != touchID && $0.y > own?.y ?? -.infinity }
        return controls.filter { $0.kind != kind }.compactMap { control in
            let inside = free.filter(control.area.contains)
            return inside.count == 1 ? (control, inside[0]) : nil
        }.max { $0.1.y < $1.1.y }
    }

    /// Lets go of the finger, for example because the trackpad stopped reporting.
    public mutating func cancel() -> Event? {
        guard let kind else { return nil }
        active = nil
        return Event(kind, .ended(wasTap: false))
    }
}
