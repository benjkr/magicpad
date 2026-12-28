/// All controls on the trackpad. Finds out which one a finger uses, and what it does there.
///
/// Only one is used at a time. The highest finger goes first, because fingers reach up while a palm or
/// thumb rests at the bottom: it takes over from one that rests on another control further down.
///
/// A control that has done something stays open when the finger lifts, until the key is let go. The next finger goes on with it, like
/// scrolling: on another control it switches to that one, and anywhere else it doesn't matter where it comes down. A long list keeps
/// all fingers while it is somewhere below its start, because going through it takes several, and they come down anywhere.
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
    /// Whether the latest finger came down beside the control that it goes on with. Then it can't press it.
    public private(set) var isOutside = false

    public init(_ controls: [Control] = Control.standard) {
        self.controls = controls
    }

    /// The control that is used right now or still open, by which finger, and what that has done so far.
    public var kind: ControlKind? { active?.control.kind }
    public var touchID: Int32? { active?.gesture.touchID }
    public var progress: GestureProgress? { active?.gesture.progress }
    /// Only for controls that go through a row of things.
    public var reach: Reach? { (active?.gesture as? ChooseGesture)?.reach }
    /// Where a finger rests that can go through this many things, until it moves.
    public func rest(count: Int) -> Reach? { (active?.gesture as? ChooseGesture)?.rest(count: count) }
    /// The same among the parts of what is chosen, if the finger went up to them.
    public var partReach: Reach? { (active?.gesture as? ChooseGesture)?.partReach }
    /// Only for controls that go through a long list.
    public var listPlace: ListPlace? { (active?.gesture as? ListGesture)?.place }

    /// Whether a finger slides, rather than just touching.
    public var isMoving: Bool { active.map { !$0.gesture.canBeInterrupted } ?? false }

    /// Feed every trackpad frame through here. `time` is in seconds. `begin` is called right when a finger
    /// takes hold of a control, also when it goes on with one, and returns its level, if it has one. `count` says how many things there are to
    /// choose from, or 0 while that isn't known yet. Then it is asked again. `parts` says what the one with this
    /// number consists of.
    public mutating func update(
        touches: [Touch], triggerHeld: Bool, time: Double, begin: (ControlKind) -> Double, count: () -> Int = { 0 },
        parts: (Int) -> Parts = { _ in .none }
    ) -> Event? {
        let start = touchID.flatMap { downSince[$0] } ?? time
        downSince = Dictionary(touches.map { ($0.id, downSince[$0.id] ?? time) }, uniquingKeysWith: { $1 })
        defer { for id in downSince.keys where touchID != nil && id != touchID { downSince[id] = -.infinity } }
        if triggerHeld, !isMoving, let (control, touch) = grip(in: touches) {
            let kind = control.kind
            isOutside = !control.area.contains(touch)
            var gesture = active.flatMap { $0.control.kind == kind ? $0.gesture : nil }
                ?? kind.gesture.make(in: control.area, jumpsToFinger: jumpsToFinger)
            // Not every gesture asks for a level.
            let level = begin(kind)
            _ = gesture.update(touches: [touch], triggerHeld: triggerHeld, time: time) { level }
            active = (control, gesture)
            return Event(kind, .began)
        }
        guard case (let control, var gesture)? = active else { return nil }
        let kind = control.kind
        // Those that rest while it is open don't take hold of it.
        let touches = gesture.touchID == nil ? [] : touches
        if var choosing = gesture as? ChooseGesture {
            choosing.parts = parts(choosing.choice?.index ?? 0)
            gesture = choosing
        }
        var event = gesture.update(touches: touches, triggerHeld: triggerHeld, time: time) { Double(count()) }
        if case .lifted(let wasTap) = event {
            let isPress = wasTap && kind.canPress && !isOutside && time - start <= Tap.limit
            if isPress { gesture.isOpen = true }
            event = gesture.isOpen ? .lifted(wasTap: isPress) : .ended
        }
        if !triggerHeld { event = event ?? .ended }
        active = !triggerHeld || event == .ended ? nil : (control, gesture)
        return event.map { Event(kind, $0) }
    }

    /// The control that is used right now stays open when the finger lifts. For a press that arrived as a click.
    public mutating func keepOpen() { active?.gesture.isOpen = true }

    /// The finger that takes hold of a control now, if any.
    private func grip(in touches: [Touch]) -> (Control, Touch)? {
        // A finger that already uses a control stays with that one.
        let own = touches.first { $0.id == touchID }
        if touchID != nil, own == nil { return nil }
        // While one is open, a thumb or palm that was already there doesn't count.
        let open = touchID == nil ? active?.control : nil
        let free = touches.filter {
            $0.id != touchID && $0.y > own?.y ?? -.infinity && (open == nil || downSince[$0.id] != -.infinity)
        }
        let isInList = (listPlace?.index ?? 0) > 0
        let others = isInList ? [] : controls.filter { $0.kind != kind }
        let highest = (others + [open].compactMap { $0 }).compactMap { control in
            let inside = free.filter(control.area.contains)
            return inside.count == 1 ? (control, inside[0]) : nil
        }.max { $0.1.y < $1.1.y }
        if let highest { return highest }
        // Beside a button, there is nothing to go on with.
        guard let open, open.kind.gesture != .press, free.count == 1 else { return nil }
        return (open, free[0])
    }

    /// Closes the control, for example because the trackpad restarts.
    public mutating func cancel() -> Event? {
        guard let kind else { return nil }
        active = nil
        return Event(kind, .ended)
    }
}
