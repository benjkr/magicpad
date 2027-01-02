import MagicPadCore
import SwiftUI

/// A control as a thick plate of clear glass that lies on top of the trackpad and bends the dots under
/// it. At the trackpad's edges it sticks out over them. Its other edges are exactly where its
/// area ends.
struct Plate<Fill: View>: View {
    @ObservedObject var look: Live<ControlItem.Look>
    let size: CGSize
    /// How much larger than in the window everything is.
    let scale: CGFloat
    /// Shows inside the glass what a finger on it does.
    @ViewBuilder let fill: () -> Fill

    var body: some View {
        // Apart from the glass itself, so that moving it doesn't draw it again.
        let frame = look.value.frame(in: size, scale: scale)
        let radius = look.value.tile?.radius ?? 22
        PlateGlass(
            radius: min(radius * scale, min(frame.width, frame.height) / 2), scale: scale, fill: fill)
            .placed(look.value, in: size, scale: scale)
    }
}

private struct PlateGlass<Fill: View>: View {
    let radius: CGFloat
    let scale: CGFloat
    let fill: () -> Fill

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            CastShadow(shape: shape, opacity: 0.55, radius: 9 * scale, y: 7 * scale)
            CastShadow(shape: shape, opacity: 0.5, radius: 1.5 * scale, y: scale)
            Color.clear.glass(in: shape)
            shape.fill(.white.opacity(0.05))
            fill().clipShape(shape)
            // Light gathers along the inside of the edge.
            shape
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.7), .white.opacity(0.08), .white.opacity(0.4)],
                        startPoint: .top, endPoint: .bottom),
                    lineWidth: 5 * scale)
                .blur(radius: 3 * scale)
                .clipShape(shape)
                .drawnOnce(edge: 9 * scale)
            GlassRim(shape: shape, strength: 1.6)
        }
    }
}

/// The symbol on a plate, on something that shows how to use it. Not part of it, because in light mode it is dark in the
/// window but white on the dimmed screen, and the stage fades between the two.
struct PlateSymbol: View {
    let item: ControlItem
    @ObservedObject var look: Live<ControlItem.Look>
    @ObservedObject var level: Live<Double?>
    @ObservedObject var latestLevel: Live<Double?>
    @ObservedObject var turns: Live<Int>
    @ObservedObject var choice: Live<Choice?>
    @ObservedObject var isPressed: Live<Bool>
    let size: CGSize
    let scale: CGFloat
    let isWhite: Bool

    init(
        item: ControlItem, look: Live<ControlItem.Look>, size: CGSize, scale: CGFloat, isWhite: Bool
    ) {
        self.item = item
        self.look = look
        level = item.level
        latestLevel = item.latestLevel
        turns = item.turns
        choice = item.choice
        isPressed = item.isPressed
        self.size = size
        self.scale = scale
        self.isWhite = isWhite
    }

    var body: some View {
        ControlFace(
            kind: item.kind, axis: look.value.area.axis,
            size: look.value.frame(in: size, scale: scale).size, scale: scale, isWhite: isWhite,
            level: level.value ?? latestLevel.value, isSliding: level.value != nil,
            turns: turns.value, choice: choice.value, isPressed: isPressed.value)
            .placed(look.value, in: size, scale: scale)
    }

    /// Whether it is white in the window. In full screen it always is.
    static var isWhiteInWindow: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}

/// A shadow around the plate, but not under it, where it would darken the clear glass.
struct CastShadow: View {
    let shape: RoundedRectangle
    let opacity: Double
    let radius: CGFloat
    let y: CGFloat

    var body: some View {
        let reach = radius * 3 + y
        shape.fill(.black.opacity(opacity))
            .offset(y: y)
            .blur(radius: radius)
            .padding(reach)
            .mask {
                Rectangle()
                    .overlay(shape.padding(reach).blendMode(.destinationOut))
                    .compositingGroup()
            }
            .drawingGroup()
            .padding(-reach)
    }
}
