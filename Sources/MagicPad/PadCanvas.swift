import AppKit
import MagicPadCore
import SwiftUI

// The trackpad in the window is a canvas: controls on it can be moved anywhere, resized, turned and dragged off.

/// Shows that the edges of a control can be dragged.
struct Grips: View {
    @ObservedObject var look: Live<ControlItem.Look>
    /// They are quiet until the pointer is on their control, so that its symbol is what stands out.
    @ObservedObject private var isPointed: Live<Bool>
    private let size: CGSize
    @Environment(\.colorScheme) private var colorScheme

    init(look: Live<ControlItem.Look>, pointed: LiveOne<ControlKind>, kind: ControlKind, size: CGSize) {
        self.look = look
        isPointed = pointed.isOn(kind)
        self.size = size
    }

    var body: some View {
        // On a small plate they are smaller, to stay clear of its symbol and round corners.
        let plate = look.value.frame(in: size, scale: 1)
        let height = plate.height
        let width = min(36, plate.width * 0.16)
        let side = min(4, plate.width * 0.06)
        let inset = min(8, height * 0.125)
        ZStack {
            HStack {
                grip(width: side, height: min(22, height * 0.45))
                Spacer()
                grip(width: side, height: min(22, height * 0.45))
            }
            .padding(.horizontal, 6)
            VStack {
                grip(width: width, height: min(4, height * 0.1))
                Spacer()
                grip(width: width, height: min(4, height * 0.1))
            }
            .padding(.vertical, inset - min(4, height * 0.1) / 2)
        }
        .drawnOnce(edge: 6)
        .opacity(look.value.tile != nil ? 0 : isPointed.value || look.value.isLifted ? 1 : 0.3)
        .animation(.easeOut(duration: 0.15), value: isPointed.value)
        .placed(look.value, in: size, scale: 1)
    }

    private func grip(width: CGFloat, height: CGFloat) -> some View {
        let isDark = colorScheme == .dark
        return Capsule()
            .fill(isDark ? Color.white.opacity(0.9) : .black.opacity(0.5))
            .frame(width: width, height: height)
            .shadow(color: .black.opacity(isDark ? 0.4 : 0), radius: 2)
    }
}

/// A small switch on the corner of the control under the pointer: whether fingers move across it, or up and down. A click
/// anywhere on it changes that.
struct TurnButton: View {
    enum Phase { case idle, pointed, pressed }

    @ObservedObject var look: Live<ControlItem.Look>
    @ObservedObject private var isPointed: Live<Bool>
    @ObservedObject var phase: Live<Phase>
    private let size: CGSize
    @Environment(\.colorScheme) private var colorScheme

    init(look: Live<ControlItem.Look>, pointed: LiveOne<ControlKind>, phase: Live<Phase>, kind: ControlKind, size: CGSize) {
        self.look = look
        isPointed = pointed.isOn(kind)
        self.phase = phase
        self.size = size
    }

    private var isShown: Bool { isPointed.value && !look.value.isLifted && look.value.tile == nil }
    private var isDark: Bool { colorScheme == .dark }
    private var isUpright: Bool { look.value.area.axis == .upright }
    private var ink: Color { isDark ? .white : .black.opacity(0.8) }

    /// How large it is, and its middle from the plate's top right corner. Far enough up to stay clear of a slider's knob.
    private static let box = CGSize(width: 50, height: 24)
    private static let inset = CGSize(width: 18, height: 5)

    static func contains(_ point: CGPoint, on plate: CGRect) -> Bool {
        CGRect(
            x: plate.maxX - inset.width - box.width / 2, y: plate.minY + inset.height - box.height / 2,
            width: box.width, height: box.height).contains(point)
    }

    var body: some View {
        ZStack {
            // The one that is on.
            Capsule().fill(isDark ? .white.opacity(0.92) : .black.opacity(0.75))
                .frame(width: 23, height: 18)
                .offset(x: isUpright ? 10.5 : -10.5)
            HStack(spacing: 0) {
                side("arrow.left.and.right", isOn: !isUpright)
                side("arrow.up.and.down", isOn: isUpright)
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.75), value: isUpright)
        .frame(width: Self.box.width, height: Self.box.height)
        .background(Capsule().fill(.white.opacity(isDark ? (phase.value == .idle ? 0.06 : 0.18) : (phase.value == .idle ? 0.4 : 0.8))))
        .panelGlass(in: Capsule())
        .overlay(GlassRim(shape: Capsule(), strength: 1.4))
        // A picture, because the shadow of glass is calculated again for each step of the animation.
        .background {
            CastShadow(
                shape: RoundedRectangle(cornerRadius: Self.box.height / 2, style: .continuous), opacity: 0.7, radius: 4.25, y: 2)
        }
        .scaleEffect(phase.value == .pressed ? 0.88 : isShown ? 1 : 0.6)
        .opacity(isShown ? 1 : 0)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: isShown)
        .animation(.easeOut(duration: 0.1), value: phase.value)
        .offset(x: Self.box.width / 2 - Self.inset.width, y: Self.inset.height - Self.box.height / 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .placed(look.value, in: size, scale: 1)
    }

    private func side(_ name: String, isOn: Bool) -> some View {
        Image(systemName: name)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(isOn ? (isDark ? Color.black.opacity(0.8) : .white) : ink.opacity(0.75))
            .frame(width: 21, height: 18)
    }
}

/// Lets the pointer move and resize the controls. It draws nothing itself.
struct PadCanvas: NSViewRepresentable {
    let model: TrackpadModel
    let size: CGSize
    /// How far it reaches past the trackpad, because plates at the edge stick out over it.
    static let margin: CGFloat = 12

    func makeNSView(context: Context) -> CanvasView {
        let view = CanvasView(model: model)
        model.mover.canvas = view
        return view
    }

    func updateNSView(_ view: CanvasView, context: Context) { view.size = size }
}

final class CanvasView: NSView {
    private let model: TrackpadModel
    var size = CGSize.zero
    private var isDragging = false
    /// The control whose switch is pressed, and where.
    private var turning: (item: ControlItem, start: CGPoint)?
    /// The same for the one whose badge is pressed.
    private var asking: (item: ControlItem, start: CGPoint)?

    init(model: TrackpadModel) {
        self.model = model
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Counted from the trackpad's top left corner, for a point in the window.
    func onTrackpad(_ point: NSPoint) -> CGPoint {
        let point = convert(point, from: nil)
        return CGPoint(x: point.x - PadCanvas.margin, y: point.y - PadCanvas.margin)
    }

    /// Where a control can be drawn without being cut off, in the same coordinates.
    var windowArea: CGRect {
        guard let window else { return .infinite }
        return CGRect(origin: onTrackpad(NSPoint(x: 0, y: window.frame.height)), size: window.frame.size).insetBy(dx: 10, dy: 10)
    }

    /// What a press there takes hold of: an edge, a corner, or the whole control.
    private func target(at point: CGPoint) -> (item: ControlItem, edges: PadArea.Edges)? {
        // One that is still growing out of its tile isn't there yet.
        for item in model.items.reversed() where item.isPlaced && item.look.value.tile == nil {
            let frame = item.look.value.frame(in: size, scale: 1)
            guard frame.insetBy(dx: -4, dy: -4).contains(point) else { continue }
            let left = point.x - frame.minX, right = frame.maxX - point.x
            let top = point.y - frame.minY, bottom = frame.maxY - point.y
            // Corners reach further than edges, because they are round. The middle always stays free.
            let corner = min(22, frame.height * 0.3, frame.width * 0.3)
            let isCorner = min(left, right) < corner && min(top, bottom) < corner
            let reachX = isCorner ? corner : min(14, frame.width * 0.2)
            let reachY = isCorner ? corner : min(12, frame.height * 0.25)
            var edges: PadArea.Edges = []
            if min(left, right) < reachX { edges.insert(left < right ? .left : .right) }
            if min(top, bottom) < reachY { edges.insert(top < bottom ? .top : .bottom) }
            return (item, edges.isEmpty ? .all : edges)
        }
        return nil
    }

    /// The control whose switch is there. Only the one under the pointer shows it.
    private func turnButton(at point: CGPoint) -> ControlItem? {
        guard let kind = model.pointed.value, kind.canTurn,
            let item = model.items.first(where: { $0.kind == kind && $0.isPlaced && $0.look.value.tile == nil })
        else { return nil }
        return TurnButton.contains(point, on: item.look.value.frame(in: size, scale: 1)) ? item : nil
    }

    /// Where the badge of Switch Apps is, if there is one.
    private var badge: (item: ControlItem, frame: CGRect)? {
        guard model.badge.value != nil,
            let item = model.items.first(where: { $0.kind == .apps && $0.isPlaced && $0.look.value.tile == nil })
        else { return nil }
        return (item, PermissionBadge.frame(on: item.look.value.frame(in: size, scale: 1)))
    }

    private func badge(at point: CGPoint) -> ControlItem? {
        // A little larger than it looks, because it is small.
        badge.flatMap { $0.frame.insetBy(dx: -3, dy: -3).contains(point) ? $0.item : nil }
    }

    private func clickBadge() {
        guard let frame = badge?.frame, let window else { return }
        let place = convert(frame.offsetBy(dx: PadCanvas.margin, dy: PadCanvas.margin), to: nil)
        model.onBadge?(window.convertToScreen(place))
    }

    override func mouseDown(with event: NSEvent) {
        let start = onTrackpad(event.locationInWindow)
        if let item = badge(at: start) {
            asking = (item, start)
            model.badgePhase.set(.pressed)
        } else if let item = turnButton(at: start) {
            turning = (item, start)
            model.turnButton.set(.pressed)
        } else if let (item, edges) = target(at: start) {
            take(item, edges, at: start)
        }
    }

    private func take(_ item: ControlItem, _ edges: PadArea.Edges, at start: CGPoint) {
        isDragging = true
        model.mover.take(item, edges, at: start)
        cursor(for: edges).set()
    }

    override func mouseDragged(with event: NSEvent) {
        let point = onTrackpad(event.locationInWindow)
        if let (item, start) = turning, hypot(point.x - start.x, point.y - start.y) > 3 {
            // The switch is on a corner, which can still be dragged.
            turning = nil
            model.turnButton.set(.idle)
            take(item, [.right, .top], at: start)
        }
        if let (item, start) = asking, hypot(point.x - start.x, point.y - start.y) > 3 {
            asking = nil
            model.badgePhase.set(.idle)
            take(item, target(at: start)?.edges ?? .all, at: start)
        }
        if isDragging { model.mover.move(to: point) }
    }

    override func mouseUp(with event: NSEvent) {
        if let (item, _) = turning {
            turning = nil
            model.mover.turn(item)
        } else if asking != nil {
            asking = nil
            clickBadge()
        } else if isDragging {
            isDragging = false
            model.mover.letGo()
        } else {
            return
        }
        showCursor(at: event.locationInWindow)
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self))
    }

    override func cursorUpdate(with event: NSEvent) { showCursor(at: event.locationInWindow) }
    override func mouseMoved(with event: NSEvent) { showCursor(at: event.locationInWindow) }
    override func mouseExited(with event: NSEvent) {
        guard !isDragging else { return }
        NSCursor.arrow.set()
        model.pointed.set(nil)
        model.turnButton.set(.idle)
        model.badgePhase.set(.idle)
    }

    /// Shows what a press on this point in the window would take hold of.
    func showCursor(at point: NSPoint) {
        guard !isDragging, turning == nil, asking == nil else { return }
        if let item = badge(at: onTrackpad(point)) {
            NSCursor.arrow.set()
            model.turnButton.set(.idle)
            model.pointed.set(item.kind)
            return model.badgePhase.set(.pointed)
        }
        model.badgePhase.set(.idle)
        if turnButton(at: onTrackpad(point)) != nil {
            NSCursor.arrow.set()
            return model.turnButton.set(.pointed)
        }
        model.turnButton.set(.idle)
        let target = target(at: onTrackpad(point))
        (target.map { cursor(for: $0.edges) } ?? .arrow).set()
        model.pointed.set(target?.item.kind)
    }

    private func cursor(for edges: PadArea.Edges) -> NSCursor {
        if edges == .all { return isDragging ? .closedHand : .openHand }
        #if compiler(>=6.2)
        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition
            switch edges {
            case .left: position = .left
            case .right: position = .right
            case .top: position = .top
            case .bottom: position = .bottom
            case [.left, .top]: position = .topLeft
            case [.right, .top]: position = .topRight
            case [.left, .bottom]: position = .bottomLeft
            default: position = .bottomRight
            }
            return .frameResize(position: position, directions: .all)
        }
        #endif
        // Earlier versions have no diagonal one.
        if edges.isDisjoint(with: [.left, .right]) { return .resizeUpDown }
        return edges.isDisjoint(with: [.top, .bottom]) ? .resizeLeftRight : .crosshair
    }
}
