import AppKit
import MagicPadCore
import SwiftUI

// The trackpad in the window is a canvas: what lies on it can be moved anywhere and resized. Those are
// the volume area and the song area. Anything else that gets an area can be a `PadItem` too.

/// Something that lies on the trackpad.
@MainActor
final class PadItem: Identifiable {
    /// How it is drawn right now.
    struct Look: Equatable {
        var area: PadArea
        /// How far it is pulled past where it can go, in points in the window.
        var pull = CGSize.zero
        /// Whether it is being moved.
        var isLifted = false
        /// Whether another item is being moved over it. Then it steps back, so that they don't mix.
        var isCovered = false
    }

    /// What is in the middle of its plate.
    enum Symbol {
        /// One of Apple's symbols, by name.
        case system(String)
        case previousAndNext
    }

    /// Changes with every movement of the pointer, so only the window shows it.
    let look: Live<Look>
    /// Where it was last put down. The full screen shows this, so dragging doesn't redraw it too.
    let resting: Live<Look>
    let standard: PadArea
    let symbol: Symbol
    private let onChange: (PadArea) -> Void

    init(
        area: PadArea, standard: PadArea, symbol: Symbol,
        onChange: @escaping (PadArea) -> Void
    ) {
        look = Live(Look(area: area))
        resting = Live(Look(area: area))
        self.standard = standard
        self.symbol = symbol
        self.onChange = onChange
    }

    var area: PadArea { resting.value.area }
    var isMoved: Bool { area != standard }

    /// Follows the pointer, which moved by `distance` since it took hold of these edges. The edges stop
    /// at the other areas. The whole item can go over them, and `putDown` finds it a free place.
    func drag(_ edges: PadArea.Edges, by distance: CGSize, in size: CGSize, around others: [PadArea]) {
        let area = area.dragged(
            edges, x: distance.width / size.width, y: -distance.height / size.height, around: others)
        var look = Look(area: area)
        if edges == .all {
            let old = self.area.rect(in: size)
            let new = area.rect(in: size)
            look.pull = CGSize(
                width: Self.resist(distance.width - (new.minX - old.minX)),
                height: Self.resist(distance.height - (new.minY - old.minY)))
            look.isLifted = true
        }
        self.look.set(look)
    }

    func setCovered(_ isCovered: Bool) {
        var look = look.value
        look.isCovered = isCovered
        self.look.set(look)
    }

    /// Follows less and less, like a list that is pulled past its end.
    private static func resist(_ distance: CGFloat) -> CGFloat {
        let limit: CGFloat = 12
        return distance * 0.5 * limit / (abs(distance) * 0.5 + limit)
    }

    /// Lets go of it, in the nearest place that is free. Without one, it goes back to where it was.
    func putDown(around others: [PadArea]) {
        let area = look.value.area
        // Resizing never goes over another area, so if it overlaps one, it already did before.
        let isMove = look.value.isLifted
        putDown(at: isMove ? area.clear(of: others) ?? self.area : area)
    }

    func putDown(at area: PadArea) {
        let look = Look(area: area)
        let isStill = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(isStill ? nil : .spring(response: 0.35, dampingFraction: 0.72)) { self.look.set(look) }
        guard look != resting.value else { return }
        resting.set(look)
        onChange(look.area)
    }
}

extension PadItem.Look {
    /// Its plate of glass on a picture of the trackpad. Near the trackpad's edge, it sticks out over it.
    func frame(in size: CGSize, scale: CGFloat) -> CGRect {
        let rect = area.rect(in: size)
        // Shrinks gradually as an edge moves away, so nothing jumps while dragging.
        let overhang = { (distance: CGFloat) in 6 * scale * max(0, 1 - distance / (14 * scale)) }
        let left = overhang(rect.minX)
        let right = overhang(size.width - rect.maxX)
        let top = overhang(rect.minY)
        let bottom = overhang(size.height - rect.maxY)
        return CGRect(
            x: rect.minX - left + pull.width * scale, y: rect.minY - top + pull.height * scale,
            width: rect.width + left + right, height: rect.height + top + bottom)
    }
}

extension PadArea {
    /// The area in a picture of the trackpad, where y runs down from the top.
    func rect(in size: CGSize) -> CGRect {
        CGRect(
            x: size.width * left, y: size.height * (1 - top),
            width: size.width * (right - left), height: size.height * (top - bottom))
    }
}

extension View {
    /// Puts something as large as the item's plate where the plate is.
    func placed(_ look: PadItem.Look, in size: CGSize, scale: CGFloat) -> some View {
        let frame = look.frame(in: size, scale: scale)
        return self
            .frame(width: frame.width, height: frame.height)
            .scaleEffect(look.isLifted ? 1.025 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: look.isLifted)
            .opacity(look.isCovered ? 0.15 : 1)
            .animation(.easeOut(duration: 0.15), value: look.isCovered)
            .position(x: frame.midX, y: frame.midY)
            .frame(width: size.width, height: size.height)
            .allowsHitTesting(false)
    }
}

/// Shows that the edges of an item can be dragged.
struct Grips: View {
    @ObservedObject var look: Live<PadItem.Look>
    let size: CGSize
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        // On a small plate they are smaller, to stay clear of its symbol and round corners.
        let plate = look.value.frame(in: size, scale: 1)
        let height = plate.height
        let width = min(36, plate.width * 0.16)
        let inset = min(8, height * 0.125)
        ZStack {
            HStack {
                grip(width: 4, height: min(22, height * 0.45))
                Spacer()
                grip(width: 4, height: min(22, height * 0.45))
            }
            .padding(.horizontal, 6)
            VStack {
                grip(width: width, height: min(4, height * 0.1))
                Spacer()
                grip(width: width, height: min(4, height * 0.1))
            }
            .padding(.vertical, inset - min(4, height * 0.1) / 2)
        }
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

/// Lets the pointer move and resize the items. It draws nothing itself.
struct PadCanvas: NSViewRepresentable {
    /// The last one is on top.
    let items: [PadItem]
    let size: CGSize
    /// How far it reaches past the trackpad, because plates at the edge stick out over it.
    static let margin: CGFloat = 12

    func makeNSView(context: Context) -> CanvasView { CanvasView() }

    func updateNSView(_ view: CanvasView, context: Context) {
        view.items = items
        view.size = size
    }
}

final class CanvasView: NSView {
    var items: [PadItem] = []
    var size = CGSize.zero
    private var drag: (item: PadItem, edges: PadArea.Edges, start: CGPoint)?

    private func areas(around item: PadItem) -> [PadArea] {
        items.filter { $0 !== item }.map(\.area)
    }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func point(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: point.x - PadCanvas.margin, y: point.y - PadCanvas.margin)
    }

    /// What a press there takes hold of: an edge, a corner, or the whole item.
    private func target(at point: CGPoint) -> (item: PadItem, edges: PadArea.Edges)? {
        for item in items.reversed() {
            let frame = item.look.value.frame(in: size, scale: 1)
            guard frame.insetBy(dx: -4, dy: -4).contains(point) else { continue }
            let left = point.x - frame.minX, right = frame.maxX - point.x
            let top = point.y - frame.minY, bottom = frame.maxY - point.y
            // Corners reach further than edges, because they are round. The middle always stays free.
            let corner = min(22, frame.height * 0.3)
            let isCorner = min(left, right) < corner && min(top, bottom) < corner
            let reachX = isCorner ? corner : 14
            let reachY = isCorner ? corner : min(12, frame.height * 0.25)
            var edges: PadArea.Edges = []
            if min(left, right) < reachX { edges.insert(left < right ? .left : .right) }
            if min(top, bottom) < reachY { edges.insert(top < bottom ? .top : .bottom) }
            return (item, edges.isEmpty ? .all : edges)
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        let start = point(event)
        guard let (item, edges) = target(at: start) else { return }
        drag = (item, edges, start)
        item.drag(edges, by: .zero, in: size, around: areas(around: item))
        cursor(for: edges).set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let point = point(event)
        drag.item.drag(
            drag.edges, by: CGSize(width: point.x - drag.start.x, height: point.y - drag.start.y), in: size,
            around: areas(around: drag.item))
        let moved = drag.item.look.value
        for item in items where item !== drag.item {
            item.setCovered(moved.isLifted && moved.area.overlaps(item.area))
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let item = drag?.item else { return }
        drag = nil
        item.putDown(around: areas(around: item))
        items.forEach { $0.setCovered(false) }
        showCursor(event)
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self))
    }

    override func cursorUpdate(with event: NSEvent) { showCursor(event) }
    override func mouseMoved(with event: NSEvent) { showCursor(event) }
    override func mouseExited(with event: NSEvent) {
        if drag == nil { NSCursor.arrow.set() }
    }

    private func showCursor(_ event: NSEvent) {
        guard drag == nil else { return }
        (target(at: point(event)).map { cursor(for: $0.edges) } ?? .arrow).set()
    }

    private func cursor(for edges: PadArea.Edges) -> NSCursor {
        if edges == .all { return drag == nil ? .openHand : .closedHand }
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
