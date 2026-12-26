import AppKit
import MagicPadCore
import SwiftUI

/// The symbol of a control on something that shows how to use it: the knob of a slider, the top one of a stack of cards to
/// swipe through, one of the parts of a divided slider, a row of a list, or a key to press. As large as its plate.
struct ControlFace: View {
    let kind: ControlKind
    let axis: PadAxis
    let size: CGSize
    /// How much larger than in the window everything is.
    let scale: CGFloat
    let isWhite: Bool
    /// Where a slider is, or nil if that isn't known.
    let level: Double?
    /// Whether a finger moves it. Then it follows without a delay.
    let isSliding: Bool
    /// How many cards went to the right so far. Less than 0 is to the left.
    let turns: Int
    /// Where a finger is in a row of things, or nil without one.
    let choice: Choice?
    let isPressed: Bool

    private var gesture: GestureKind { kind.gesture }
    private var isAcross: Bool { axis == .across || gesture == .press }
    /// Along the way the finger goes, and across it.
    private var length: CGFloat { isAcross ? size.width : size.height }
    private var side: CGFloat { isAcross ? size.height : size.width }
    private var ink: Color { isWhite ? .white : .black }

    var body: some View {
        let isStill = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        ZStack {
            switch gesture {
            case .slide: slider.animation(isSliding || isStill ? nil : .spring(response: 0.35, dampingFraction: 0.85), value: level)
            case .swipe: cards.animation(isStill ? nil : .spring(response: 0.45, dampingFraction: 0.78), value: turns)
            case .choose: parts.animation(isStill ? nil : .spring(response: 0.25, dampingFraction: 0.8), value: choice)
            case .list: rows.animation(isStill ? nil : .spring(response: 0.25, dampingFraction: 0.8), value: choice)
            case .press: key
            }
        }
        .frame(width: size.width, height: size.height)
        // It turns along with its control.
        .animation(isStill ? nil : .spring(response: 0.38, dampingFraction: 0.8), value: isAcross)
        // Until it has turned, a long line would stick out.
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: min(22 * scale, min(size.width, size.height) / 2), style: .continuous))
        .allowsHitTesting(false)
    }

    private func symbol(in height: CGFloat) -> some View {
        ControlSymbol(kind: kind, height: height * symbolPart, level: level)
            // The arrows go the way the finger does.
            .rotationEffect(.degrees(kind == .songs && !isAcross ? -90 : 0))
            .foregroundStyle(ink.opacity(isWhite ? 1 : 0.75))
            // Clear glass can have anything behind it.
            .shadow(color: .black.opacity(isWhite ? 0.45 : 0), radius: 2 * scale)
    }

    /// How much of a knob, a card or a key the symbol fills. Wide ones need to be lower.
    private var symbolPart: CGFloat {
        switch kind {
        case .songs: return 0.36
        case .playPause, .missionControl, .position, .showDesktop, .keepAwake, .volume: return 0.4
        default: return 0.45
        }
    }

    // MARK: Slider

    private var slider: some View {
        let track = SliderTrack(isAcross: isAcross, length: length, side: side, scale: scale)
        let place = track.place(of: level ?? 0.5)
        let height = 5 * scale
        return ZStack {
            ZStack(alignment: .leading) {
                Capsule().fill(ink.opacity(0.22))
                Capsule().fill(ink.opacity(level == nil ? 0 : 0.8)).frame(width: max(track.reach + place, height))
            }
            .frame(width: track.reach * 2, height: height)
            // Counted from the knob, so that the line stays on it while they turn.
            .offset(x: -place)
            // Not under the knob, which is of glass.
            .mask {
                Rectangle().padding(-track.reach)
                    .overlay {
                        Circle().frame(width: track.knob + 5 * scale, height: track.knob + 5 * scale)
                            .scaleEffect(isSliding ? Self.held : 1)
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
            }
            // Drawn from left to right. On an upright control it goes from bottom to top.
            .rotationEffect(.degrees(isAcross ? 0 : -90))
            ZStack {
                Raised(shape: Circle(), scale: scale, isWhite: isWhite)
                symbol(in: track.knob)
            }
            .frame(width: track.knob, height: track.knob)
            .scaleEffect(isSliding ? Self.held : 1)
        }
        .offset(isAcross ? CGSize(width: place, height: 0) : CGSize(width: 0, height: -place))
        .animation(.spring(response: 0.25, dampingFraction: 0.65), value: isSliding)
    }

    /// How much larger the knob is while a finger moves it.
    private static let held: CGFloat = 1.12

    // MARK: Parts

    /// A slider in as many parts as there are things to choose from. At rest it stands in the middle, because it goes both ways.
    private var parts: some View {
        let track = SliderTrack(isAcross: isAcross, length: length, side: side, scale: scale)
        let count = choice?.count ?? 5, current = choice?.index ?? count / 2, part = length / CGFloat(count)
        let place = track.place(ofPart: current, of: count)
        let shape = RoundedRectangle(cornerRadius: track.knob * 0.27, style: .continuous)
        return ZStack {
            HStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { index in
                    Capsule().fill(ink.opacity(index == current ? 0 : 0.4))
                        .frame(width: part * 0.64, height: 5 * scale)
                        .frame(width: part)
                }
            }
            .frame(width: length)
            .mask {
                // Clear of the grips, and not under the knob, which is of glass.
                Rectangle().frame(width: max(length - 26 * scale, 0))
                    .overlay {
                        shape.frame(width: track.knob + 5 * scale, height: track.knob + 5 * scale)
                            .offset(x: place)
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
            }
            .rotationEffect(.degrees(isAcross ? 0 : -90))
            ZStack {
                Raised(shape: shape, scale: scale, isWhite: isWhite)
                symbol(in: track.knob)
            }
            .frame(width: track.knob, height: track.knob)
            .scaleEffect(choice == nil ? 1 : Self.held)
            .offset(isAcross ? CGSize(width: place, height: 0) : CGSize(width: 0, height: -place))
        }
    }

    // MARK: Rows

    /// A list, with the row that stands out at the finger. At rest that is the first one.
    private var rows: some View {
        let count = 6, current = choice.map { $0.count - 1 - $0.index } ?? 0
        let width = min(size.width - 28 * scale, 150 * scale), height = min(34 * scale, size.height * 0.24)
        // Clear of the grips.
        let step = max(size.height - 30 * scale - height, 0) / CGFloat(count - 1)
        let place = { (row: Int) in (CGFloat(row) - CGFloat(count - 1) / 2) * step }
        let shape = RoundedRectangle(cornerRadius: height * 0.3, style: .continuous)
        return ZStack {
            ForEach(0..<count, id: \.self) { row in
                HStack(spacing: 6 * scale) {
                    RoundedRectangle(cornerRadius: 2.5 * scale, style: .continuous).frame(width: 10 * scale, height: 10 * scale)
                    Capsule().frame(height: 4 * scale)
                }
                .foregroundStyle(ink.opacity(0.35))
                .frame(width: width * 0.82)
                .offset(y: place(row))
                // Not under the one that stands out, which is of glass.
                .opacity(abs(place(row) - place(current)) < height / 2 + 7 * scale ? 0 : 1)
            }
            ZStack {
                Raised(shape: shape, scale: scale, isWhite: isWhite)
                symbol(in: height * 1.15)
            }
            .frame(width: width, height: height)
            .scaleEffect(choice == nil ? 1 : 1.05)
            .offset(y: place(current))
        }
    }

    // MARK: Cards

    private var cards: some View {
        // On a low upright control, the outer cards stay clear of the grips.
        let room = isAcross ? length * 0.36 : (length / 2 - 11 * scale) / 1.12
        return CardDeck(turn: CGFloat(turns), height: min(42 * scale, side * 0.62, room), isAcross: isAcross, ink: ink, scale: scale) {
            Raised(shape: $0, scale: scale, isWhite: isWhite)
        } symbol: {
            symbol(in: $0)
        }
    }

    // MARK: Key

    private var key: some View {
        let side = min(46 * scale, min(size.width, size.height) * 0.62)
        let shape = RoundedRectangle(cornerRadius: side * 0.27, style: .continuous)
        return ZStack {
            // It stands on its lower edge, which disappears when it is down.
            shape.fill(isWhite ? Color.white.opacity(0.16) : .black.opacity(0.2))
                .overlay(shape.strokeBorder(ink.opacity(0.3), lineWidth: scale))
                .offset(y: isPressed ? 0 : 3.5 * scale)
            ZStack {
                Raised(shape: shape, scale: scale, isWhite: isWhite)
                symbol(in: side)
            }
            .offset(y: isPressed ? 2 * scale : 0)
        }
        .frame(width: side, height: side)
        .scaleEffect(isPressed ? 0.93 : 1)
        .offset(y: -1.5 * scale)
        .animation(isPressed ? .easeOut(duration: 0.06) : .spring(response: 0.32, dampingFraction: 0.5), value: isPressed)
    }
}

/// Where the knob of a slider can go.
struct SliderTrack {
    let isAcross: Bool
    let length: CGFloat
    let side: CGFloat
    let scale: CGFloat

    var knob: CGFloat { min(40 * scale, side * 0.62, length * 0.42) }
    /// The ends stay clear of the grips. An upright one can be so low that it needs every bit of room.
    var reach: CGFloat { max(length / 2 - (isAcross ? 18 * scale : min(18 * scale, length * 0.18)), knob / 2) }

    /// The middle of the knob, from the middle of the track.
    func place(of level: Double) -> CGFloat { (level * 2 - 1) * (reach - knob / 2) }

    /// The same for a slider in parts. The knob stays inside at the ends, also when the parts are smaller than it is.
    func place(ofPart part: Int, of count: Int) -> CGFloat {
        let end = max(length / 2 - knob / 2 - 12 * scale, 0)
        return min(max((CGFloat(part) + 0.5) / CGFloat(count) * length - length / 2, -end), end)
    }

    /// How much of it lights up around the knob.
    func light(of count: Int) -> CGFloat { max(length / CGFloat(count), min(knob + 24 * scale, length)) }
}

/// Cards in a row that goes on forever: one in front, and two on each side behind it. With every turn, the next one comes
/// to the front.
private struct CardDeck<Front: View, Symbol: View>: View, Animatable {
    var turn: CGFloat
    let height: CGFloat
    let isAcross: Bool
    let ink: Color
    let scale: CGFloat
    @ViewBuilder let front: (RoundedRectangle) -> Front
    @ViewBuilder let symbol: (CGFloat) -> Symbol

    var animatableData: CGFloat {
        get { turn }
        set { turn = newValue }
    }

    var body: some View {
        let shift = turn - turn.rounded()
        let size = isAcross ? CGSize(width: height * 1.2, height: height) : CGSize(width: height, height: height * 1.2)
        ZStack {
            ForEach(-3...3, id: \.self) { slot in
                let place = CGFloat(slot) + shift
                if abs(place) < 2.5 { card(at: place).zIndex(-abs(place)) }
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: height * 0.26, style: .continuous) }

    private func offset(at place: CGFloat) -> CGSize {
        let distance = place * height * 0.3
        return isAcross ? CGSize(width: distance, height: 0) : CGSize(width: 0, height: -distance)
    }

    private func size(at place: CGFloat) -> CGFloat { 1 - 0.17 * abs(place) }

    /// 0 is in front.
    private func card(at place: CGFloat) -> some View {
        let depth = abs(place)
        let isFront = max(1 - depth, 0)
        // The outermost ones appear and disappear.
        let isShown = min(max((2.5 - depth) * 2, 0), 1)
        return ZStack {
            shape
                .strokeBorder(ink.opacity(max(0.9 - 0.3 * depth, 0)), lineWidth: 1.2 * scale)
                .background(shape.fill(ink.opacity(max(0.24 - 0.08 * depth, 0))))
                .opacity(1 - isFront)
            front(shape).opacity(isFront)
            symbol(height).opacity(isFront)
        }
        .scaleEffect(size(at: place))
        .offset(offset(at: place))
        // Of those behind, only what sticks out, because the one in front is of glass.
        .mask {
            Rectangle().padding(-height)
                .overlay {
                    if depth > 0.5 {
                        let before = place - (place < 0 ? -1 : 1)
                        shape.scaleEffect(size(at: before)).offset(offset(at: before)).blendMode(.destinationOut)
                    }
                }
                .compositingGroup()
        }
        .opacity(isShown)
    }
}

/// A piece that stands out of the plate, to put a finger on.
private struct Raised<S: InsettableShape>: View {
    let shape: S
    let scale: CGFloat
    let isWhite: Bool

    var body: some View {
        shape
            .fill(LinearGradient(
                colors: isWhite ? [.white.opacity(0.42), .white.opacity(0.2)] : [.white.opacity(0.9), .white.opacity(0.6)],
                startPoint: .top, endPoint: .bottom))
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.95), .white.opacity(0.25), .white.opacity(0.5)],
                        startPoint: .top, endPoint: .bottom),
                    lineWidth: scale)
            }
            .shadow(color: .black.opacity(isWhite ? 0.35 : 0.25), radius: 3 * scale, y: 1.5 * scale)
    }
}
