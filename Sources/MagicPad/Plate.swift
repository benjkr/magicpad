import SwiftUI

/// An area as a thick plate of clear glass that lies on top of the trackpad and bends the dots under
/// it. At the trackpad's edges it sticks out over them. Its other edges are exactly where the area
/// ends.
struct Plate<Fill: View>: View {
    @ObservedObject var look: Live<PadItem.Look>
    let size: CGSize
    /// How much larger than in the window everything is.
    let scale: CGFloat
    /// Shows inside the glass what a finger on the area does.
    @ViewBuilder let fill: () -> Fill

    var body: some View {
        // Apart from the glass itself, so that moving it doesn't draw it again.
        PlateGlass(height: look.value.frame(in: size, scale: scale).height, scale: scale, fill: fill)
            .placed(look.value, in: size, scale: scale)
    }
}

private struct PlateGlass<Fill: View>: View {
    let height: CGFloat
    let scale: CGFloat
    let fill: () -> Fill

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(22 * scale, height / 2), style: .continuous)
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
            GlassRim(shape: shape, strength: 1.6)
        }
    }
}

/// The symbols at both ends of a plate. Not part of it, because in light mode they are dark in the
/// window but white on the dimmed screen, and the stage fades between the two.
struct PlateSymbols: View {
    let item: PadItem
    @ObservedObject var look: Live<PadItem.Look>
    let size: CGSize
    let scale: CGFloat
    let isWhite: Bool

    var body: some View {
        HStack {
            Image(systemName: item.symbols.left)
            Spacer()
            Image(systemName: item.symbols.right)
        }
        .font(.system(size: 15 * scale, weight: .medium))
        .foregroundStyle(isWhite ? Color.white : .black.opacity(0.75))
        // Clear glass can have anything behind it.
        .shadow(color: .black.opacity(isWhite ? 0.45 : 0), radius: 2 * scale)
        .padding(.horizontal, 24 * scale)
        .placed(look.value, in: size, scale: scale)
    }

    /// Whether they are white in the window. In full screen they always are.
    static var isWhiteInWindow: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}

/// A shadow around the plate, but not under it, where it would darken the clear glass.
private struct CastShadow: View {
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
            .padding(-reach)
    }
}
