import AppKit
import MagicPadCore
import SwiftUI

/// The volume area as a thick plate of clear glass that lies on top of the trackpad and bends the
/// dots under it. Where the area reaches the trackpad's edge, the plate sticks out over it. Its
/// other edges are exactly where the area ends.
struct VolumeRegion: View {
    @ObservedObject var model: TrackpadModel
    let size: CGSize
    /// How much larger than in the window everything is.
    let scale: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    static func frame(of area: VolumeArea, in size: CGSize, scale: CGFloat) -> CGRect {
        let rect = area.rect(in: size)
        // Shrinks gradually as an edge moves away, so nothing jumps while dragging.
        let overhang = { (distance: CGFloat) in 6 * scale * max(0, 1 - distance / (14 * scale)) }
        let left = overhang(rect.minX)
        let right = overhang(size.width - rect.maxX)
        let top = overhang(0)
        return CGRect(
            x: rect.minX - left, y: -top, width: rect.width + left + right, height: rect.height + top)
    }

    var body: some View {
        let frame = Self.frame(of: model.area, in: size, scale: scale)
        let shape = RoundedRectangle(cornerRadius: min(22 * scale, frame.height / 2), style: .continuous)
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
        .frame(width: frame.width, height: frame.height)
        .position(x: frame.midX, y: frame.midY)
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }
}

/// The speakers on the plate. Not part of it, because in light mode they are dark in the window but
/// white on the dimmed screen, and the stage fades between the two.
struct VolumeSymbols: View {
    @ObservedObject var model: TrackpadModel
    let size: CGSize
    let scale: CGFloat
    let isWhite: Bool

    var body: some View {
        let frame = VolumeRegion.frame(of: model.area, in: size, scale: scale)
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
        .frame(width: frame.width, height: frame.height)
        .position(x: frame.midX, y: frame.midY)
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }

    /// Whether they are white in the window. In full screen they always are.
    static var isWhiteInWindow: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}

/// What to grab to move an edge of the area.
struct RegionGrip: View {
    let isBottom: Bool
    /// On a low plate the grips are smaller, to stay clear of the speakers and the round corners.
    let plateHeight: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    /// How far the bottom one is inside the edge.
    static func bottomInset(plateHeight: CGFloat) -> CGFloat { min(8, plateHeight * 0.125) }

    var body: some View {
        let isDark = colorScheme == .dark
        Capsule()
            .fill(isDark ? Color.white.opacity(0.9) : .black.opacity(0.5))
            .frame(width: isBottom ? 36 : 4, height: isBottom ? min(4, plateHeight * 0.1) : min(22, plateHeight * 0.45))
            .shadow(color: .black.opacity(isDark ? 0.4 : 0), radius: 2)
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
