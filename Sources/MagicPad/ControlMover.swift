import AppKit
import MagicPadCore
import SwiftUI

/// Moves controls with the pointer: around on the trackpad, onto it from the arsenal, and off it again.
/// All points are in the window's picture of the trackpad, counted from its top left corner.
@MainActor
final class ControlMover {
    enum Drag: Equatable {
        /// From the arsenal. `isOff` until it is over the trackpad.
        case adding(ControlKind, isOff: Bool)
        /// From the trackpad. `isOff` once letting go would remove it.
        case moving(ControlKind, isOff: Bool)
        /// It was just let go where it doesn't fit.
        case noRoom(ControlKind)
    }

    /// For the text and the arsenal. It only changes when one of these does, not with every movement.
    let drag = Live<Drag?>(nil)
    weak var canvas: CanvasView?
    private unowned let model: TrackpadModel
    private let tiles = NSHashTable<TileView>.weakObjects()

    private struct Hold {
        var item: ControlItem
        var edges: PadArea.Edges
        var start: CGPoint
        var grab: UnitPoint
        var isNew = false
        var isOff = false
    }
    private var hold: Hold?

    init(model: TrackpadModel) { self.model = model }

    /// How far outside the trackpad the pointer has to be for the control to come off.
    private static let reach: CGFloat = 26
    private static let flight = Animation.spring(response: 0.32, dampingFraction: 0.86)
    private static let flightTime = 0.3

    private func others(than item: ControlItem) -> [PadArea] {
        model.items.filter { $0 !== item && $0.isPlaced }.map(\.area)
    }

    // MARK: Dragging

    func take(_ item: ControlItem, _ edges: PadArea.Edges, at point: CGPoint) {
        guard let canvas else { return }
        let frame = item.look.value.frame(in: canvas.size, scale: 1)
        let grab = UnitPoint(x: (point.x - frame.minX) / frame.width, y: (point.y - frame.minY) / frame.height)
        hold = Hold(item: item, edges: edges, start: point, grab: edges == .all ? grab : .center)
        move(to: point)
    }

    func move(to point: CGPoint) {
        guard let canvas, var hold else { return }
        if hold.edges == .all {
            let pad = CGRect(origin: .zero, size: canvas.size)
            // It comes off a little later than it snaps on, so that it doesn't flicker at the edge.
            let isNear = hold.isOff ? pad.contains(point) : pad.insetBy(dx: -Self.reach, dy: -Self.reach).contains(point)
            hold.isOff = !isNear
            let kind = hold.item.kind
            drag.set(hold.isNew ? .adding(kind, isOff: hold.isOff) : .moving(kind, isOff: hold.isOff))
        }
        self.hold = hold
        hold.item.drag(
            hold.edges, by: CGSize(width: point.x - hold.start.x, height: point.y - hold.start.y), in: canvas.size,
            around: others(than: hold.item), isOff: hold.isOff, grab: hold.grab, window: canvas.windowArea)
        let moved = hold.item.look.value
        for item in model.items where item !== hold.item && item.isPlaced {
            item.setCovered(moved.isLifted && !moved.isOff && moved.area.overlaps(item.area))
        }
    }

    func letGo() {
        guard let hold else { return }
        self.hold = nil
        drag.set(nil)
        model.items.forEach { if $0 !== hold.item, $0.isPlaced { $0.setCovered(false) } }
        let item = hold.item
        if hold.isOff { return remove(item) }
        let area = item.look.value.area
        // Resizing never goes over another control, so if it overlaps one, it already did before.
        guard hold.edges == .all else { return put(item, at: area) }
        if let place = Control(item.kind, area: area).placed(around: others(than: item)) {
            put(item, at: place.area)
        } else if hold.isNew {
            sayNoRoom(for: item.kind)
            remove(item)
        } else {
            put(item, at: item.area)
        }
    }

    /// Changes the way fingers move on it.
    func turn(_ item: ControlItem) {
        guard let turned = item.control.turned(around: others(than: item)) else { return sayNoRoom(for: item.kind) }
        put(item, at: turned.area)
    }

    private func put(_ item: ControlItem, at area: PadArea) {
        item.putDown(at: area)
        item.isPlaced = true
        model.controlsChanged()
    }

    private func sayNoRoom(for kind: ControlKind) {
        NSSound.beep()
        drag.set(.noRoom(kind))
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [drag] in
            MainActor.assumeIsolated { if drag.value == .noRoom(kind) { drag.set(nil) } }
        }
    }

    // MARK: Arsenal

    func register(_ tile: TileView) { tiles.add(tile) }

    /// Makes a control look like its tile, in the tile's place. Without a tile, the control disappears and appears
    /// where it is.
    private func asTile(_ look: ControlItem.Look, of kind: ControlKind) -> ControlItem.Look {
        var look = look
        guard let canvas, let window = canvas.window,
            let tile = tiles.allObjects.first(where: { $0.kind == kind && $0.window === window })
        else {
            look.scale = 0.6
            return look
        }
        let frame = tile.convert(tile.shape.rest(in: tile.bounds.size), to: nil)
        let point = canvas.onTrackpad(NSPoint(x: frame.midX, y: frame.midY))
        look.pull = .zero
        look.tile = nil
        let plate = look.frame(in: canvas.size, scale: 1)
        // The point where the pointer held it goes to the tile's middle.
        look.pull = CGSize(
            width: point.x - plate.minX - plate.width * look.grab.x,
            height: point.y - plate.minY - plate.height * look.grab.y)
        look.tile = ControlItem.Tile(size: frame.size, radius: tile.shape.radius)
        return look
    }

    /// Adds a control that was picked up in the arsenal, hanging from the pointer. It grows out of `tile`.
    fileprivate func pickUp(_ kind: ControlKind, at point: CGPoint, from tile: ControlItem.Tile) {
        guard let canvas, !model.has(kind) else { return }
        let area = Control(kind, x: 0.5, y: 0.5).area
        var loose = ControlItem.Look(area: area)
        loose.isOff = true
        let plate = loose.frame(in: canvas.size, scale: 1), shown = loose.size(of: plate), window = canvas.windowArea
        // The pointer holds it in the middle, or where all of it is inside the window.
        let hold = { (grab: CGFloat, point: CGFloat, length: CGFloat, low: CGFloat, high: CGFloat) in
            max(min(grab, (point - low) / length, 1), (point + length - high) / length, 0)
        }
        let grab = UnitPoint(
            x: hold(0.5, point.x, plate.width * shown, window.minX, window.maxX),
            y: hold(0.5, point.y, plate.height * shown, window.minY, window.maxY))
        let control = Control(
            kind, x: point.x / canvas.size.width - (grab.x - 0.5) * (area.right - area.left),
            y: 1 - point.y / canvas.size.height + (grab.y - 0.5) * (area.top - area.bottom))
        let item = ControlItem(control, isPlaced: false)
        self.hold = Hold(item: item, edges: .all, start: point, grab: grab, isNew: true, isOff: true)
        var look = item.look.value
        look.tile = tile
        item.look.set(look)
        // Before it is shown, so that it starts out in the right place.
        move(to: point)
        model.add(item)
        // Next time around, so that it starts as its tile.
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard !item.isLeaving else { return }
                var look = item.look.value
                look.tile = nil
                ControlItem.animate(Self.flight) { item.look.set(look) }
            }
        }
    }

    /// For a click on a tile: puts the control where there is room for it.
    func add(_ kind: ControlKind) {
        guard !model.has(kind) else { return }
        // Low in the middle, where most trackpads still have room.
        guard let control = Control(kind, x: 0.5, y: 0.25).placed(around: model.controls.map(\.area)) else {
            return sayNoRoom(for: kind)
        }
        add(control)
    }

    private func add(_ control: Control) {
        let item = ControlItem(control)
        // It starts out as its tile.
        item.look.set(asTile(item.look.value, of: control.kind))
        model.add(item)
        model.controlsChanged()
        // Next time around, so that it starts from its tile.
        DispatchQueue.main.async {
            MainActor.assumeIsolated { ControlItem.animate(Self.flight) { item.look.set(item.resting.value) } }
        }
    }

    /// Lets a control fly back to its tile.
    func remove(_ item: ControlItem) {
        item.isPlaced = false
        item.isLeaving = true
        // Its tile comes back right away, and the full screen doesn't show it any more either.
        var look = item.look.value
        look.isLifted = false
        item.look.set(look)
        var gone = item.resting.value
        gone.opacity = 0
        item.resting.set(gone)
        model.controlsChanged()
        // Next time around, so that it starts from where it was let go.
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated {
                var look = asTile(item.look.value, of: item.kind)
                look.opacity = 0
                ControlItem.animate(Self.flight) { item.look.set(look) }
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.flightTime) { [weak model] in
                    MainActor.assumeIsolated { model?.drop(item) }
                }
            }
        }
    }

    /// Back to how it was at first.
    func reset() {
        for item in model.items where item.isPlaced && !Control.standard.contains(where: { $0.kind == item.kind }) {
            remove(item)
        }
        for control in Control.standard {
            if let item = model.items.first(where: { $0.kind == control.kind && $0.isPlaced }) {
                item.putDown(at: control.area)
            } else {
                add(control)
            }
        }
        model.controlsChanged()
    }
}

// MARK: Tiles

/// Makes a view in the arsenal into something to pick up: put it over a tile with `.overlay`. Dragging takes the
/// control out, a click puts it on the trackpad, and pointing at it explains it.
struct TileHandle: NSViewRepresentable {
    let model: TrackpadModel
    let kind: ControlKind
    let tile: TileShape

    func makeNSView(context: Context) -> TileView { TileView(model: model, kind: kind, shape: tile) }
    func updateNSView(_ view: TileView, context: Context) {
        view.kind = kind
        view.shape = tile
    }
}

/// The tile at the top of a handle, whose name is below it.
struct TileShape {
    var size: CGSize
    var radius: CGFloat
    /// How much larger it is under the pointer.
    var growth: CGFloat

    /// Without the pointer on it, in the coordinates of the handle, which count from the bottom.
    func rest(in handle: CGSize) -> CGRect {
        CGRect(x: (handle.width - size.width) / 2, y: handle.height - size.height, width: size.width, height: size.height)
    }

    /// Where the pointer holds it, and how large it is then.
    func held(at point: CGPoint, in handle: CGSize) -> ControlItem.Tile {
        let rest = rest(in: handle)
        return ControlItem.Tile(
            size: CGSize(width: size.width * growth, height: size.height * growth), radius: radius * growth,
            grab: UnitPoint(
                x: 0.5 + (point.x - rest.midX) / rest.width / growth, y: 0.5 + (rest.midY - point.y) / rest.height / growth))
    }
}

final class TileView: NSView {
    private let model: TrackpadModel
    var kind: ControlKind
    var shape: TileShape
    private var monitor: Any?

    init(model: TrackpadModel, kind: ControlKind, shape: TileShape) {
        self.model = model
        self.kind = kind
        self.shape = shape
        super.init(frame: .zero)
        model.mover.register(self)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { nil }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityLabel() -> String? { kind.title }
    override func accessibilityPerformPress() -> Bool {
        model.mover.add(kind)
        return true
    }

    override func mouseDown(with event: NSEvent) {
        guard !model.has(kind), monitor == nil, let canvas = model.mover.canvas else { return }
        let start = event.locationInWindow, kind = kind, mover = model.mover
        let isFirstClick = event.clickCount == 1
        let tile = shape.held(at: convert(start, from: nil), in: bounds.size)
        var isPickedUp = false
        // Not through this view's own events, because the pointer is over the trackpad by the end.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { event in
            MainActor.assumeIsolated {
                let point = event.locationInWindow
                if event.type == .leftMouseUp {
                    self.monitor.map(NSEvent.removeMonitor)
                    self.monitor = nil
                    NSCursor.arrow.set()
                    // A double click counts once, also where there is no room for the control.
                    if isPickedUp { mover.letGo() } else if isFirstClick { mover.add(kind) }
                    // Its control may be under the pointer by now.
                    if self.model.has(kind) { canvas.showCursor(at: point) }
                } else if isPickedUp {
                    mover.move(to: canvas.onTrackpad(point))
                } else if hypot(point.x - start.x, point.y - start.y) > 3 {
                    isPickedUp = true
                    NSCursor.closedHand.set()
                    mover.pickUp(kind, at: canvas.onTrackpad(point), from: tile)
                }
            }
            return event
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
        #if DEV_BUILD
        // Tells tests where the tiles are on the screen.
        if let window, window === model.mover.canvas?.window, let screen = window.screen {
            let frame = window.convertToScreen(convert(bounds, to: nil))
            print("tile \(kind) \(frame.midX) \(screen.frame.maxY - frame.midY) \(frame.width) \(frame.height)")
        }
        #endif
    }

    override func cursorUpdate(with event: NSEvent) {
        if monitor == nil { (model.has(kind) ? NSCursor.arrow : .openHand).set() }
    }
    override func mouseEntered(with event: NSEvent) {
        // A place whose control is on the trackpad has nothing to pick up.
        if !model.has(kind) { model.pointed.set(kind) }
    }
    override func mouseExited(with event: NSEvent) {
        // Once its control is on the trackpad, that says whether the pointer is on it.
        if model.pointed.value == kind, !model.has(kind) { model.pointed.set(nil) }
        if monitor == nil { NSCursor.arrow.set() }
    }
}
