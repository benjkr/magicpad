import MagicPadCore
import SwiftUI

/// The arsenal holds the controls that can be dragged onto the trackpad: a panel next to it, like Control Center. Every
/// control has its place and its name, and looks like how it is used. What is on the trackpad leaves its place empty, so
/// nothing ever moves.
struct Arsenal: View {
    let model: TrackpadModel

    private static let size = WindowLayout.arsenal.size
    private static let margin: CGFloat = 14
    private static let gap: CGFloat = 8
    private static var width: CGFloat { size.width - 2 * margin }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            title("Sliders")
            grid(.slide, columns: 2, height: 46, spacing: Self.gap)
            grid(.choose, .list, columns: 2, height: 46, spacing: Self.gap).padding(.top, Self.gap)
            title("Swipes").padding(.top, 14)
            grid(.swipe, columns: 2, height: 70, spacing: Self.gap)
            title("Buttons").padding(.top, 14)
            grid(.press, columns: 5, height: 75, spacing: 0)
        }
        .padding(.horizontal, Self.margin)
        .frame(width: Self.size.width, height: Self.size.height)
        .background { ArsenalGlass(drag: model.mover.drag) }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
            .frame(height: 16)
            .padding(.bottom, 7)
    }

    private func grid(_ gestures: GestureKind..., columns: Int, height: CGFloat, spacing: CGFloat) -> some View {
        let kinds = ControlKind.allCases.filter { gestures.contains($0.gesture) }
        let width = (Self.width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
        return VStack(alignment: .leading, spacing: Self.gap) {
            ForEach(0..<(kinds.count + columns - 1) / columns, id: \.self) { row in
                HStack(spacing: spacing) {
                    ForEach(kinds.dropFirst(row * columns).prefix(columns), id: \.self) { kind in
                        ArsenalTile(model: model, kind: kind, width: width).frame(width: width, height: height)
                    }
                }
            }
        }
    }
}

/// The glass that the tiles lie on. It lights up when a control is about to come back.
private struct ArsenalGlass: View {
    @ObservedObject var drag: Live<ControlMover.Drag?>
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isLit = drag.value?.returning != nil
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        ZStack {
            Color.clear.glass(in: shape)
            shape.fill(.white.opacity((colorScheme == .dark ? 0.06 : 0.25) + (isLit ? 0.08 : 0)))
            GlassRim(shape: shape, strength: isLit ? 1.6 : 0.8)
        }
        .animation(.easeOut(duration: 0.2), value: isLit)
    }
}

private struct ArsenalTile: View {
    @ObservedObject private var model: TrackpadModel
    @ObservedObject private var drag: Live<ControlMover.Drag?>
    @ObservedObject private var pointed: Live<Bool>
    private let kind: ControlKind
    private let width: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    init(model: TrackpadModel, kind: ControlKind, width: CGFloat) {
        self.model = model
        self.kind = kind
        self.width = width
        drag = model.mover.drag
        pointed = model.pointed.isOn(kind)
    }

    /// Whether its control goes back there when it is let go now.
    private var isLit: Bool { drag.value?.returning == kind }
    private var isAway: Bool { model.has(kind) }
    private var isPointed: Bool { !isAway && pointed.value }
    private var isDark: Bool { colorScheme == .dark }
    private var ink: Color { isDark ? .white : .black.opacity(0.8) }

    private var tile: CGSize {
        switch kind.gesture {
        case .slide, .choose, .list: return CGSize(width: width, height: 46)
        case .swipe: return CGSize(width: width, height: 50)
        case .press: return CGSize(width: 44, height: 44)
        }
    }
    private var radius: CGFloat { kind.gesture == .swipe ? 16 : tile.height / 2 }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }
    private static let growth: CGFloat = 1.05

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                shape.fill(.black.opacity(isDark ? 0.16 : 0.06))
                    .overlay(shape.strokeBorder(.white.opacity(isLit ? 0.95 : 0.16), lineWidth: isLit ? 1.5 : 1))
                    .opacity(isAway ? 1 : 0)
                plate
                    .opacity(isAway ? 0 : 1)
                    // It turns into its control, which starts in the same place, so it is gone at once.
                    .animation(.easeOut(duration: isAway ? 0.06 : 0.25), value: isAway)
                content.opacity(isAway ? (isLit ? 0.7 : 0.28) : 1)
            }
            .frame(width: tile.width, height: tile.height)
            .scaleEffect(isPointed ? Self.growth : 1)
            if kind.gesture == .swipe || kind.gesture == .press {
                name(size: kind.gesture == .press ? 10 : 11)
                    .multilineTextAlignment(.center)
                    // The longest word is a little wider than its column.
                    .padding(.horizontal, -3)
                    .opacity(isAway && !isLit ? 0.45 : 0.9)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .animation(.easeOut(duration: 0.15), value: isLit)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: isPointed)
        .overlay {
            TileHandle(
                model: model, kind: kind,
                tile: TileShape(size: tile, radius: radius, growth: isPointed ? Self.growth : 1))
        }
        .frame(width: width)
    }

    private func name(size: CGFloat) -> some View {
        // Under a button there is only room for one word, or two short ones.
        let words = kind.title.split(separator: " ")
        let isNarrow = kind.gesture == .press && words.count > 1
        let title = isNarrow ? words.dropLast().joined(separator: " ") + "\n" + words[words.count - 1] : kind.title
        return Text(title).font(.system(size: size, weight: .medium)).foregroundStyle(ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var plate: some View {
        let light = isDark ? (0.24, 0.13) : (0.85, 0.6), more = isPointed ? 0.12 : 0
        return shape
            .fill(LinearGradient(
                colors: [.white.opacity(light.0 + more), .white.opacity(light.1 + more)],
                startPoint: .top, endPoint: .bottom))
            .overlay(GlassRim(shape: shape, strength: isPointed ? 1.3 : 0.7))
            .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
            .drawnOnce(edge: 8)
    }

    /// Shows how it is used.
    @ViewBuilder
    private var content: some View {
        switch kind.gesture {
        case .slide, .choose, .list:
            HStack(spacing: 7) {
                ZStack {
                    Circle().fill(.white.opacity(isDark ? 0.2 : 0.9))
                        .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                    symbol
                }
                .frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 6) {
                    name(size: 11).lineLimit(1).fixedSize()
                    if kind.gesture == .list {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(0..<3, id: \.self) { Capsule().fill(ink.opacity($0 == 0 ? 0.85 : 0.25)).frame(height: 2) }
                        }
                    } else if kind.gesture == .slide {
                        Capsule().fill(ink.opacity(0.25))
                            .overlay(alignment: .leading) { Capsule().fill(ink.opacity(0.85)).frame(width: 34) }
                            .frame(height: 3)
                    } else {
                        HStack(spacing: 4) {
                            ForEach(0..<6, id: \.self) { Capsule().fill(ink.opacity($0 == 0 ? 0.85 : 0.25)).frame(height: 3) }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 5)
            .padding(.trailing, 10)
        case .swipe:
            HStack(spacing: 0) {
                Image(systemName: "chevron.compact.left").opacity(0.5)
                symbol.frame(maxWidth: .infinity)
                Image(systemName: "chevron.compact.right").opacity(0.5)
            }
            .font(.system(size: 17))
            .foregroundStyle(ink)
            .padding(.horizontal, 9)
        case .press: symbol
        }
    }

    private var symbol: some View { ControlSymbol(kind: kind, height: kind.tileSymbolHeight).foregroundStyle(ink) }
}

private extension ControlMover.Drag {
    /// The control that goes back to the arsenal when it is let go now.
    var returning: ControlKind? {
        if case .moving(let kind, isOff: true) = self { return kind }
        return nil
    }
}

private extension ControlKind {
    /// So that all of them look equally large on a tile of 40 points.
    var tileSymbolHeight: CGFloat {
        switch self {
        case .songs: return 12.5
        case .missionControl, .showDesktop, .position, .playPause: return 15
        default: return 17
        }
    }
}
