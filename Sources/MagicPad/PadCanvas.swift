import AppKit
import MagicPadCore
import SwiftUI

// The trackpad in the window is a canvas: controls on it can be moved anywhere, resized and dragged off.

/// Shows that the edges of a control can be dragged.
struct Grips: View {
    @ObservedObject var look: Live<ControlItem.Look>
    /// They are quiet until the pointer is on their control, so that its symbol is what stands out.
    @ObservedObject var pointed: Live<ControlKind?>
    let kind: ControlKind
    let size: CGSize
    @Environment(\.colorScheme) private var colorScheme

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
        .opacity(look.value.tile != nil ? 0 : pointed.value == kind || look.value.isLifted ? 1 : 0.3)
        .animation(.easeOut(duration: 0.15), value: pointed.value == kind)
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

    override func mouseDown(with event: NSEvent) {
        let start = onTrackpad(event.locationInWindow)
        guard let (item, edges) = target(at: start) else { return }
        isDragging = true
        model.mover.take(item, edges, at: start)
        cursor(for: edges).set()
    }

    override func mouseDragged(with event: NSEvent) {
        if isDragging { model.mover.move(to: onTrackpad(event.locationInWindow)) }
    }

    override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        isDragging = false
        model.mover.letGo()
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
    }

    /// Shows what a press on this point in the window would take hold of.
    func showCursor(at point: NSPoint) {
        guard !isDragging else { return }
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
