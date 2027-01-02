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
            .foregroundStyle(ink.opacity(isWhite ? 1 : 0.75))
            // Clear glass can have anything behind it.
            .shadow(color: .black.opacity(isWhite ? 0.45 : 0), radius: 2 * scale)
            // That of a slider changes with the level, but only a few times on the whole way.
            .drawnOnce(edge: 10 * scale)
            // The arrows go the way the finger does.
            .rotationEffect(.degrees(kind == .songs && !isAcross ? -90 : 0))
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
        let height = 5 * scale, gap = (track.knob + 5 * scale) * (isSliding ? Self.held : 1)
        // Counted from the knob, so that the line stays on it while they turn.
        let start = -track.reach - place
        return ZStack {
            ZStack {
                CutLine(start: start, end: track.reach - place, gap: gap, radius: gap / 2).fill(ink.opacity(0.22))
                CutLine(start: start, end: start + max(track.reach + place, height), gap: gap, radius: gap / 2).fill(ink.opacity(level == nil ? 0 : 0.8))
            }
            .frame(width: track.knob, height: height)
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
            ZStack {
                ForEach(0..<count, id: \.self) { index in
                    let middle = (CGFloat(index) + 0.5) * part - length / 2
                    // Clear of the grips.
                    CutLine(
                        start: middle - part * 0.32, end: middle + part * 0.32, gap: track.knob + 5 * scale, place: place, radius: track.knob * 0.27,
                        most: max(length / 2 - 13 * scale, 0)
                    )
                    .fill(ink.opacity(index == current ? 0 : 0.4))
                }
            }
            .frame(width: track.knob, height: 5 * scale)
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
        // Of those behind, only what sticks out, because the one in front is of glass.
        let card = frame(at: place), hole = depth > 0.5 ? frame(at: place - (place < 0 ? -1 : 1)) : .zero
        return ZStack {
            CardBehind(card: card, hole: hole).fill(ink.opacity(max(0.24 - 0.08 * depth, 0)))
                .overlay(CardBehind(card: card, hole: hole, line: 1.2 * scale * size(at: place)).fill(ink.opacity(max(0.9 - 0.3 * depth, 0))))
                .opacity(1 - isFront)
            ZStack {
                front(shape).opacity(isFront)
                symbol(height).opacity(isFront)
            }
            .scaleEffect(size(at: place))
            .offset(offset(at: place))
            .clipShape(Around(hole: hole))
        }
        .opacity(isShown)
    }

    /// Where a card is, counted from the middle.
    private func frame(at place: CGFloat) -> CGRect {
        let middle = offset(at: place), long = height * 1.2 * size(at: place), short = height * size(at: place)
        let card = isAcross ? CGSize(width: long, height: short) : CGSize(width: short, height: long)
        return CGRect(x: middle.width - card.width / 2, y: middle.height - card.height / 2, width: card.width, height: card.height)
    }
}

/// A card behind the front one, or only its edge, without what the next one covers. That is cut out of its shape, because a mask would be
/// drawn into pictures of its own whenever something moves near it. Where they are is counted from the middle.
private struct CardBehind: Shape {
    var card: CGRect, hole: CGRect
    /// How wide its edge is, or 0 for all of it.
    var line: CGFloat = 0

    var animatableData: AnimatablePair<AnimatablePair<CGRect.AnimatableData, CGRect.AnimatableData>, CGFloat> {
        get { .init(.init(card.animatableData, hole.animatableData), line) }
        set { (card.animatableData, hole.animatableData, line) = (newValue.first.first, newValue.first.second, newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        var path = Self.outline(card, in: rect)
        if line > 0 { path = path.subtracting(Self.outline(card, in: rect, inset: line)) }
        if hole.width > 0 { path = path.subtracting(Self.outline(hole, in: rect)) }
        return Path(path)
    }

    static func outline(_ card: CGRect, in rect: CGRect, inset: CGFloat = 0) -> CGPath {
        // One side is 1.2 times as long as the other.
        let radius = (card.width + card.height) / 2.2 * 0.26
        return Path(
            roundedRect: card.offsetBy(dx: rect.midX, dy: rect.midY).insetBy(dx: inset, dy: inset),
            cornerRadius: max(radius - inset, 0), style: .continuous
        ).cgPath
    }
}

/// Everything but what the next card covers, if there is anything.
private struct Around: Shape {
    var hole: CGRect

    var animatableData: CGRect.AnimatableData {
        get { hole.animatableData }
        set { hole.animatableData = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let all = Path(rect.insetBy(dx: -rect.width, dy: -rect.height))
        return hole.width > 0 ? Path(all.cgPath.subtracting(CardBehind.outline(hole, in: rect))) : all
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
            .drawnOnce(edge: 11 * scale)
    }
}

/// A line with round ends and a gap for the knob on it, which is of glass. The gap is cut out of its shape, because it moves with the
/// finger, and a mask would have to be drawn into pictures of its own each time. As high as its frame, and counted from the middle of that.
private struct CutLine: Shape {
    var start: CGFloat, end: CGFloat
    /// How large the gap is, and where its middle is.
    var gap: CGFloat, place: CGFloat = 0
    let radius: CGFloat
    /// It is cut off this far from the middle.
    var most = CGFloat.infinity

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(.init(start, end), .init(gap, place)) }
        set { (start, end, gap, place) = (newValue.first.first, newValue.first.second, newValue.second.first, newValue.second.second) }
    }

    func path(in rect: CGRect) -> Path {
        let line = CGRect(x: rect.midX + start, y: rect.minY, width: max(end - start, 0), height: rect.height)
        let hole = CGRect(x: rect.midX + place - gap / 2, y: rect.midY - gap / 2, width: gap, height: gap)
        let isWhole = line.minX >= rect.midX - most && line.maxX <= rect.midX + most, hasGap = hole.intersects(line)
        if hasGap, isWhole, let pieces = pieces(of: line, around: hole) { return pieces }
        var path = Path(roundedRect: line, cornerRadius: min(line.width, line.height) / 2, style: .continuous).cgPath
        if !isWhole {
            path = path.intersection(CGPath(rect: CGRect(x: rect.midX - most, y: rect.minY, width: 2 * most, height: rect.height), transform: nil))
        }
        guard hasGap else { return Path(path) }
        return Path(path.subtracting(Path(roundedRect: hole, cornerRadius: min(radius, gap / 2), style: .continuous).cgPath))
    }

    /// What is left and right of the gap. Cutting out any shape takes long for something that is done for every picture on the screen, and nearly
    /// always it is just this. Nil where the gap is at the round end of the line.
    private func pieces(of line: CGRect, around hole: CGRect) -> Path? {
        let half = line.height / 2, round = min(radius, gap / 2), middle = line.midY
        guard round > half else { return nil }
        // On a round gap, the line ends a little later at its upper and lower edge than in its middle.
        let bend = gap / 2 - round < half ? round - (round * round - half * half).squareRoot() : 0
        let isLeft = hole.minX > line.minX, isRight = hole.maxX < line.maxX
        guard !isLeft || hole.minX - line.minX > half, !isRight || line.maxX - hole.maxX > half else { return nil }
        return Path { path in
            if isLeft {
                path.move(to: CGPoint(x: hole.minX + bend, y: line.maxY))
                path.addLine(to: CGPoint(x: line.minX + half, y: line.maxY))
                path.addArc(center: CGPoint(x: line.minX + half, y: middle), radius: half, startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
                path.addLine(to: CGPoint(x: hole.minX + bend, y: line.minY))
                path.addQuadCurve(to: CGPoint(x: hole.minX + bend, y: line.maxY), control: CGPoint(x: hole.minX - bend, y: middle))
                path.closeSubpath()
            }
            if isRight {
                path.move(to: CGPoint(x: hole.maxX - bend, y: line.minY))
                path.addLine(to: CGPoint(x: line.maxX - half, y: line.minY))
                path.addArc(center: CGPoint(x: line.maxX - half, y: middle), radius: half, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
                path.addLine(to: CGPoint(x: hole.maxX - bend, y: line.maxY))
                path.addQuadCurve(to: CGPoint(x: hole.maxX - bend, y: line.minY), control: CGPoint(x: hole.maxX + bend, y: middle))
                path.closeSubpath()
            }
        }
    }
}
