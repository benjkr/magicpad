/// A tap on a control. Pressing the trackpad down there counts too, but arrives as a click.
public struct PressGesture: PadGesture {
    /// Where it has to start.
    public var area: PadArea
    public var isOpen = false

    private var start: (touch: Touch, time: Double)?
    private var hasMoved = false

    public init(area: PadArea) { self.area = area }

    public var touchID: Int32? { start?.touch.id }
    public var progress: GestureProgress { .press }
    public var canBeInterrupted: Bool { true }

    public mutating func update(
        touches: [Touch], triggerHeld: Bool, time: Double, level: () -> Double
    ) -> GestureEvent? {
        guard let start else {
            guard let touch = newFinger(in: touches, triggerHeld: triggerHeld) else { return nil }
            start = (touch, time)
            hasMoved = false
            return .began
        }
        guard triggerHeld else {
            self.start = nil
            isOpen = false
            return .ended
        }
        guard let touch = touches.first(where: { $0.id == start.touch.id }) else {
            self.start = nil
            return .lifted(wasTap: !hasMoved && time - start.time <= Tap.limit)
        }
        for axis in [PadAxis.across, .upright]
        where abs(axis.position(of: touch) - axis.position(of: start.touch)) >= Tap.deadZone {
            hasMoved = true
        }
        return nil
    }
}
