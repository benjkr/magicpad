import AppKit
import MagicPadCore
import SwiftUI

/// A control in the window: where it is drawn, and what lights up in it.
@MainActor
final class ControlItem: Identifiable {
    /// The size and shape of a tile in the arsenal.
    struct Tile: Equatable {
        var size: CGSize
        /// How round its corners are.
        var radius: CGFloat
        /// Where the pointer holds it.
        var grab = UnitPoint.center
    }

    /// How it is drawn right now.
    struct Look: Equatable {
        var area: PadArea
        /// How far it is pulled past where it can go, in points in the window.
        var pull = CGSize.zero
        /// Whether it is being moved.
        var isLifted = false
        /// Whether another control is being moved over it. Then it steps back, so that they don't mix.
        var isCovered = false
        /// Whether it hangs from the pointer outside the trackpad.
        var isOff = false
        /// Where the pointer holds it.
        var grab = UnitPoint.center
        /// What it looks like before it grows out of its tile, and when it goes back.
        var tile: Tile?
        /// For disappearing and appearing without a tile.
        var scale: CGFloat = 1
        var opacity = 1.0
    }

    let kind: ControlKind
    /// Changes with every movement of the pointer, so only the window shows it.
    let look: Live<Look>
    /// Where it was last put down. The full screen shows this, so dragging doesn't redraw it too.
    let resting: Live<Look>
    /// False until it is put down on the trackpad for the first time, and from when it is taken off.
    var isPlaced: Bool
    /// Whether it is on its way back to the arsenal.
    var isLeaving = false

    /// How far a slide has come, or nil without one.
    let level = Live<Double?>(nil)
    /// Where a slider is, also without a slide. Nil until that is known.
    let latestLevel = Live<Double?>(nil)
    /// What a swipe has skipped to, until the finger lifts.
    let skip = Live<Skip?>(nil)
    /// How many times it was swiped to the next one, less those to the previous one.
    let turns = Live(0)
    /// Where the finger is in a row of things, or nil until it has gone far enough.
    let choice = Live<Choice?>(nil)
    let isPressed = Live(false)

    init(_ control: Control, isPlaced: Bool = true) {
        kind = control.kind
        look = Live(Look(area: control.area))
        resting = Live(Look(area: control.area))
        self.isPlaced = isPlaced
    }

    var control: Control { Control(kind, area: resting.value.area) }
    var area: PadArea { resting.value.area }

    /// Lights up what a finger does on it.
    func show(_ progress: GestureProgress?, isTouched: Bool) {
        if case .slide(let level) = progress {
            latestLevel.set(level)
            self.level.set(level)
        } else {
            level.set(nil)
        }
        if case .swipe(let skip) = progress {
            if let skip, self.skip.value == nil { turns.set(turns.value + (skip == .next ? 1 : -1)) }
            self.skip.set(skip)
        } else {
            skip.set(nil)
        }
        switch progress {
        case .choose(let choice): self.choice.set(choice)
        // It has too many for one part each. The first one is at the top, which is the last one of an upright control.
        case .list(let place):
            choice.set(place.map {
                Choice(index: 5 - Int(($0.position / Double(max($0.count - 1, 1)) * 5).rounded(.up)), count: 6)
            })
        default: choice.set(nil)
        }
        isPressed.set(isTouched && progress == .press)
    }

    /// Asks for the level of a slider, in the background.
    func updateLevel() {
        guard level.value == nil, let control = ControlActions.level(of: kind) else { return }
        control.perform { [weak self] in
            let latest = control.read()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.level.value == nil else { return }
                    self.latestLevel.set(latest)
                }
            }
        }
    }

    // MARK: Moving

    /// Follows the pointer, which moved by `distance` since it took hold of these edges. The edges stop
    /// at the other controls. The whole control can go over them, and `placed(around:)` finds it a free place.
    /// With `isOff` it also leaves the trackpad, but not the window, which would cut it off.
    func drag(
        _ edges: PadArea.Edges, by distance: CGSize, in size: CGSize, around others: [PadArea], isOff: Bool,
        grab: UnitPoint, window: CGRect
    ) {
        let area = control.dragged(
            edges, x: distance.width / size.width, y: -distance.height / size.height, around: others).area
        var look = Look(area: area)
        if edges == .all {
            let old = self.area.rect(in: size)
            let new = area.rect(in: size)
            let rest = CGSize(
                width: distance.width - (new.minX - old.minX), height: distance.height - (new.minY - old.minY))
            look.pull = CGSize(width: Self.resist(rest.width), height: Self.resist(rest.height))
            look.isLifted = true
            look.isOff = isOff
            look.grab = grab
            if isOff {
                // As large as when it is new, because that is how it goes back. The pointer still holds it at
                // the same place.
                look.area = Control(kind, x: 0.5, y: 0.5).area
                let new = look.area.rect(in: size)
                look.pull = CGSize(
                    width: old.minX + old.width * grab.x + distance.width - new.minX - new.width * grab.x,
                    height: old.minY + old.height * grab.y + distance.height - new.minY - new.height * grab.y)
                let frame = look.frame(in: size, scale: 1), shown = look.size(of: frame)
                let left = frame.minX + frame.width * grab.x * (1 - shown)
                let top = frame.minY + frame.height * grab.y * (1 - shown)
                look.pull.width += min(max(left, window.minX), window.maxX - frame.width * shown) - left
                look.pull.height += min(max(top, window.minY), window.maxY - frame.height * shown) - top
            }
        }
        // It may not have started to grow yet.
        look.tile = self.look.value.tile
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

    func putDown(at area: PadArea) {
        var look = Look(area: area)
        // The point where the pointer held it stays the same, or else it would sway as it lands.
        look.grab = self.look.value.grab
        Self.animate(.spring(response: 0.35, dampingFraction: 0.72)) { [look] in self.look.set(look) }
        resting.set(look)
    }

    static func animate(_ animation: Animation, _ change: () -> Void) {
        let isStill = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(isStill ? nil : animation, change)
    }
}

extension ControlItem.Look {
    /// Its plate of glass on a picture of the trackpad. Near the trackpad's edge, it sticks out over it.
    func frame(in size: CGSize, scale: CGFloat) -> CGRect {
        let rect = area.rect(in: size)
        // Shrinks gradually as an edge moves away, so nothing jumps while dragging.
        let overhang = { (distance: CGFloat) in 6 * scale * max(0, 1 - distance / (14 * scale)) }
        let left = overhang(rect.minX)
        let right = overhang(size.width - rect.maxX)
        let top = overhang(rect.minY)
        let bottom = overhang(size.height - rect.maxY)
        let frame = CGRect(
            x: rect.minX - left + pull.width * scale, y: rect.minY - top + pull.height * scale,
            width: rect.width + left + right, height: rect.height + top + bottom)
        guard let tile else { return frame }
        // The pointer stays where it is while the tile grows.
        let width = tile.size.width * scale, height = tile.size.height * scale
        return CGRect(
            x: frame.minX + frame.width * grab.x - width * tile.grab.x,
            y: frame.minY + frame.height * grab.y - height * tile.grab.y, width: width, height: height)
    }

    /// Where the pointer holds that frame.
    var held: UnitPoint { tile?.grab ?? grab }

    /// Next to the trackpad it is no larger than something to pick up.
    func size(of frame: CGRect) -> CGFloat {
        if tile != nil { return 1 }
        if isOff { return min(0.85, 170 / frame.width, 100 / frame.height) }
        return isLifted ? 1.025 : 1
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
    /// Puts something as large as the control's plate where the plate is.
    func placed(_ look: ControlItem.Look, in size: CGSize, scale: CGFloat) -> some View {
        let frame = look.frame(in: size, scale: scale)
        return self
            .frame(width: frame.width, height: frame.height)
            .scaleEffect(look.size(of: frame), anchor: look.held)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: look.isLifted)
            // Where the pointer holds it stays in place when it changes its size.
            .offset(x: frame.width * (0.5 - look.held.x), y: frame.height * (0.5 - look.held.y))
            .animation(.spring(response: 0.3, dampingFraction: 0.75), value: look.isOff)
            .opacity(look.isCovered ? 0.15 : 1)
            .animation(.easeOut(duration: 0.15), value: look.isCovered)
            .scaleEffect(look.scale)
            .opacity(look.opacity)
            .position(
                x: frame.minX + frame.width * look.held.x, y: frame.minY + frame.height * look.held.y)
            .frame(width: size.width, height: size.height)
            .allowsHitTesting(false)
            .zIndex(look.isLifted ? 1 : 0)
    }
}
