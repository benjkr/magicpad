import AppKit
import MagicPadCore
import SwiftUI

/// The arsenal holds the controls that can be dragged onto the trackpad: a shelf of glass that works like the Dock.
/// Tiles grow under the pointer and say their name, and the others close up as soon as one is taken.
struct Arsenal: View {
    @ObservedObject var model: TrackpadModel
    @ObservedObject private var drag: Live<ControlMover.Drag?>
    @ObservedObject private var pointed: Live<ControlKind?>
    @ObservedObject private var pointer: Live<CGFloat?>

    init(model: TrackpadModel) {
        self.model = model
        drag = model.mover.drag
        pointed = model.pointed
        pointer = model.shelfPointer
    }

    private static let size = WindowLayout.arsenal.size
    private static let tile: CGFloat = 40
    /// From one tile to the next.
    private static let step: CGFloat = 43
    /// More between sliders, swipes and buttons.
    private static let gap: CGFloat = 15
    /// From the outer tiles to the ends of the shelf.
    private static let margin: CGFloat = 9

    /// Sliders, swipes and buttons.
    private static let groups = [GestureKind.slide, .swipe, .press].map { gesture in
        ControlKind.allCases.filter { $0.gesture == gesture }
    }

    /// A tile, or the line before a group.
    private struct Place: Identifiable {
        var kind: ControlKind?
        var id: String
        /// Its middle, while nothing grows.
        var x: CGFloat
    }

    var body: some View {
        let places = places
        let low = places.first?.x ?? middle, high = places.last?.x ?? middle
        let left = moved(low) - growth(at: low) * Self.tile / 2 - Self.margin
        let right = moved(high) + growth(at: high) * Self.tile / 2 + Self.margin
        ZStack(alignment: .topLeading) {
            ShelfGlass(isLit: drag.value?.returning != nil)
                .frame(width: right - left)
                .position(x: (left + right) / 2, y: Self.size.height / 2)
                .opacity(places.isEmpty ? 0 : 1)
            ForEach(places) { place in
                Group {
                    if let kind = place.kind {
                        ShelfTile(
                            kind: kind, isOut: kind == drag.value?.returning,
                            isPointed: kind == named(places)?.kind, height: min((growth(at: place.x) - 1) * 8, 1))
                            .frame(width: Self.tile, height: Self.tile)
                            .scaleEffect(growth(at: place.x), anchor: .bottom)
                    } else {
                        Capsule().fill(.primary.opacity(0.25)).frame(width: 1, height: 30)
                    }
                }
                .position(x: moved(place.x), y: Self.size.height / 2)
                // A tile that leaves turns into its control, which starts in the same place.
                .transition(.asymmetric(
                    insertion: .scale(scale: 0.4, anchor: UnitPoint(x: place.x / Self.size.width, y: 0.5))
                        .combined(with: .opacity),
                    removal: .opacity.animation(.easeOut(duration: 0.06))))
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.78), value: places.map(\.id))
        // Close to the pointer while it moves, and calmly back once it is gone.
        .animation(
            pointer.value == nil ? .spring(response: 0.32, dampingFraction: 0.85)
                : .interactiveSpring(response: 0.16, dampingFraction: 0.9),
            value: pointer.value)
        .overlay(alignment: .topLeading) { bubble(over: named(places)) }
        .overlay { ShelfPointer(pointer: pointer) }
        // They stay where they are while the tiles grow, so that nothing flickers under the pointer.
        .overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ForEach(places) { place in
                    if let kind = place.kind {
                        TileHandle(model: model, kind: kind)
                            .frame(width: Self.step, height: Self.size.height)
                            .position(x: place.x, y: Self.size.height / 2)
                    }
                }
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private var middle: CGFloat { Self.size.width / 2 }

    /// Those that were taken leave no gap. One that comes back gets its place as soon as it is off the trackpad.
    private var places: [Place] {
        var places: [Place] = []
        var x: CGFloat = 0
        for group in Self.groups {
            let shown = group.filter { !model.has($0) || $0 == drag.value?.returning }
            if shown.isEmpty { continue }
            if !places.isEmpty {
                places.append(Place(id: "before \(group[0])", x: x + Self.gap / 2))
                x += Self.gap
            }
            for kind in shown {
                places.append(Place(kind: kind, id: kind.rawValue, x: x + Self.step / 2))
                x += Self.step
            }
        }
        for index in places.indices { places[index].x += middle - x / 2 }
        return places
    }

    // MARK: Growing

    /// How much larger the tile under the pointer gets, and how far away tiles still grow.
    private static let most: CGFloat = 0.5
    private static let range: CGFloat = 110

    /// Where the pointer is, if tiles grow around it.
    private var center: CGFloat? {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return nil }
        return pointer.value
    }

    /// Where the pointer holds the tile that belongs to this handle, and how large the tile is there.
    static func tile(at point: CGPoint, in handle: CGSize) -> ControlItem.Tile {
        let side = tile * (NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : 1 + most)
        // Tiles grow upwards, and sideways around the pointer.
        let bottom = (handle.height + tile) / 2
        let x = 0.5 + (point.x - handle.width / 2) / tile, y = 1 - (bottom - point.y) / side
        return ControlItem.Tile(side: side, grab: UnitPoint(x: x, y: y))
    }

    private func growth(at x: CGFloat) -> CGFloat {
        guard let center, abs(x - center) < Self.range else { return 1 }
        let wave = cos((x - center) / Self.range * .pi / 2)
        return 1 + Self.most * wave * wave
    }

    /// Where something is once the tiles between it and the pointer have grown. Under the pointer nothing moves.
    private func moved(_ x: CGFloat) -> CGFloat {
        guard let center else { return x }
        let distance = min(max(x - center, -Self.range), Self.range)
        return x + Self.most * (distance / 2 + Self.range / (2 * .pi) * sin(distance / Self.range * .pi))
    }

    // MARK: Name

    /// The tile under the pointer.
    private func named(_ places: [Place]) -> Place? {
        guard pointer.value != nil, let kind = pointed.value else { return nil }
        return places.first { $0.kind == kind }
    }

    /// Glides from one tile to the next.
    private func bubble(over place: Place?) -> some View {
        ZStack {
            if let place, let kind = place.kind {
                Text(kind.title)
                    .font(.system(size: 13, weight: .medium))
                    .fixedSize()
                    .id(kind)
                    .transition(.asymmetric(
                        insertion: .opacity.animation(.easeOut(duration: 0.12).delay(0.05)),
                        removal: .opacity.animation(.easeOut(duration: 0.05))))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 4.5)
                    .panelGlass(in: Capsule())
                    .overlay(GlassRim(shape: Capsule()))
                    .position(x: moved(place.x), y: -29)
                    .transition(
                        .scale(scale: 0.7, anchor: UnitPoint(x: place.x / Self.size.width, y: -0.3)).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.24, dampingFraction: 0.86), value: place?.id)
        .allowsHitTesting(false)
    }
}

/// The glass that the tiles lie on. It lights up when a control is about to come back.
private struct ShelfGlass: View {
    let isLit: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 19, style: .continuous)
        ZStack {
            Color.clear.glass(in: shape)
            shape.fill(.white.opacity((colorScheme == .dark ? 0.06 : 0.25) + (isLit ? 0.08 : 0)))
            GlassRim(shape: shape, strength: isLit ? 1.6 : 0.8)
        }
        .animation(.easeOut(duration: 0.2), value: isLit)
    }
}

/// A tile of glass, or the place that is open for it while its control hangs from the pointer.
private struct ShelfTile: View {
    let kind: ControlKind
    /// Whether its control goes back there when it is let go now.
    let isOut: Bool
    let isPointed: Bool
    /// How far it stands out of the shelf, whose edge then doesn't show through it.
    let height: Double
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 11, style: .continuous) }

    var body: some View {
        ZStack {
            slot.opacity(isOut ? 1 : 0)
            plate.opacity(isOut ? 0 : 1).scaleEffect(isOut ? 0.8 : 1)
            ControlSymbol(kind: kind, height: symbolHeight)
                .foregroundStyle(isDark ? Color.white : .black.opacity(0.8))
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.65), value: isOut)
        .animation(.easeOut(duration: 0.15), value: isPointed)
    }

    /// So that all of them look equally large.
    private var symbolHeight: CGFloat {
        switch kind {
        case .songs: return 12.5
        case .missionControl, .showDesktop, .position, .playPause: return 15
        default: return 17
        }
    }

    private var plate: some View {
        let light = isDark ? (0.26, 0.12) : (0.85, 0.55)
        let more = isPointed ? 0.12 : 0
        return shape
            .fill(LinearGradient(
                colors: [.white.opacity(light.0 + more), .white.opacity(light.1 + more)],
                startPoint: .top, endPoint: .bottom))
            .background(shape.fill(Color(white: isDark ? 0.2 : 0.9)).opacity(height))
            .overlay(GlassRim(shape: shape, strength: isPointed ? 1.3 : 0.7))
            .shadow(color: .black.opacity(0.15 + 0.2 * height), radius: 2 + 3 * height, y: 1 + 3 * height)
    }

    /// Pressed into the shelf.
    private var slot: some View {
        shape
            .fill(.white.opacity(isDark ? 0.18 : 0.6))
            .overlay(shape.strokeBorder(.white.opacity(0.95), lineWidth: 1.5))
    }
}

private extension ControlMover.Drag {
    /// The control that goes back to the arsenal when it is let go now.
    var returning: ControlKind? {
        if case .moving(let kind, isOff: true) = self { return kind }
        return nil
    }
}

/// Tells where the pointer is on the shelf, from its left end.
private struct ShelfPointer: NSViewRepresentable {
    let pointer: Live<CGFloat?>

    func makeNSView(context: Context) -> PointerView { PointerView(pointer: pointer) }
    func updateNSView(_ view: PointerView, context: Context) {}

    final class PointerView: NSView {
        private let pointer: Live<CGFloat?>

        init(pointer: Live<CGFloat?>) {
            self.pointer = pointer
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }

        override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
        override func mouseMoved(with event: NSEvent) {
            // Tiles don't grow while something is dragged over them.
            guard NSEvent.pressedMouseButtons == 0 else { return }
            pointer.set(convert(event.locationInWindow, from: nil).x)
        }
        override func mouseExited(with event: NSEvent) { pointer.set(nil) }
    }
}
