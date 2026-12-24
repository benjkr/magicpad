import AppKit
import MagicPadCore
import SwiftUI

/// The volume area as a thick plate of clear glass that lies on top of the trackpad and bends the
/// dots under it. At the trackpad's edges it sticks out over them. Its other edges are exactly
/// where the area ends.
struct VolumeRegion: View {
    let model: TrackpadModel
    @ObservedObject var look: Live<PadItem.Look>
    let size: CGSize
    /// How much larger than in the window everything is.
    let scale: CGFloat

    var body: some View {
        // Apart from the plate itself, so that moving it doesn't draw it again.
        Plate(model: model, height: look.value.frame(in: size, scale: scale).height, scale: scale)
            .placed(look.value, in: size, scale: scale)
    }
}

private struct Plate: View {
    @ObservedObject var model: TrackpadModel
    let height: CGFloat
    let scale: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(22 * scale, height / 2), style: .continuous)
        ZStack {
            CastShadow(shape: shape, opacity: 0.55, radius: 9 * scale, y: 7 * scale)
            CastShadow(shape: shape, opacity: 0.5, radius: 1.5 * scale, y: scale)
            Color.clear.glass(in: shape)
            shape.fill(.white.opacity(0.05))
            // White hardly shows in the light window, but does on the dimmed screen.
            LevelFill(
                level: model.level,
                color: colorScheme == .light && !model.isExpanded ? .black.opacity(0.22) : .white.opacity(0.45))
                .clipShape(shape)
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

/// The speakers on the plate. Not part of it, because in light mode they are dark in the window but
/// white on the dimmed screen, and the stage fades between the two.
struct VolumeSymbols: View {
    @ObservedObject var look: Live<PadItem.Look>
    let size: CGSize
    let scale: CGFloat
    let isWhite: Bool

    var body: some View {
        HStack {
            Image(systemName: "speaker.fill")
            Spacer()
            Image(systemName: "speaker.wave.3.fill")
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

/// How much of the plate is filled during a slide.
private struct LevelFill: View {
    @ObservedObject var level: Live<Double?>
    let color: Color

    var body: some View {
        GeometryReader { space in
            if let level = level.value {
                Rectangle().fill(color).frame(width: space.size.width * level)
            }
        }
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
