import AppKit

enum PlaybackSymbol {
    case play, pause
    /// Both, for when macOS doesn't tell which.
    case either

    var opposite: Self {
        switch self {
        case .play: return .pause
        case .pause: return .play
        case .either: return .either
        }
    }
}

/// Three pieces with four corners, and a line around them that makes the corners round. Any of these
/// can turn into any other.
private struct Outline {
    var corners: [CGPoint]
    var line: Double

    /// Goes a part of the way that is between two others.
    func moved(from old: Outline, to new: Outline, _ share: Double) -> Outline {
        Outline(
            corners: corners.indices.map {
                CGPoint(
                    x: corners[$0].x + (new.corners[$0].x - old.corners[$0].x) * share,
                    y: corners[$0].y + (new.corners[$0].y - old.corners[$0].y) * share)
            },
            line: line + (new.line - old.line) * share)
    }

    var path: CGPath {
        let path = CGMutablePath()
        for start in stride(from: 0, to: corners.count, by: 4) {
            path.addLines(between: Array(corners[start..<start + 4]))
            path.closeSubpath()
        }
        return path
    }
}

/// The bar that shows the level, and folds up into a play or pause symbol. This only changes layers.
/// Core Animation does the movement.
///
/// What folds up is the whole length of the bar, not the part that is filled. That is always as long,
/// so it looks the same at every volume, and the level can follow the finger from the start.
@MainActor
final class LevelBar {
    struct Place: Equatable {
        var bar = CGRect(x: 0, y: 0, width: 100, height: 6)
        /// The middle of the symbol, and how much larger it is than usual.
        var symbol = CGPoint.zero
        var scale: CGFloat = 1
    }

    /// The symbol is only bright while it is small, so that it never looks like a full bar.
    private static let foldFade = 0.3
    private static let unfoldFade = 0.12
    /// Gives the popup a head start, so that it never cuts off the bar.
    private static let unfoldDelay = 0.035
    /// The level waits until the bar has reached it.
    private static let fillDelay = 0.19

    let layer = CALayer()
    /// The whole length of the bar, or the symbol.
    private let shape = CAShapeLayer()
    private let fill = CALayer()

    private var place = Place()
    private var symbol: PlaybackSymbol?
    private struct Movement {
        var from: Outline, to: Outline, motion: Motion, start: Double, swings: Bool

        func progress(at time: Double) -> Double { swings ? motion.swing(at: time - start) : motion.progress(at: time - start) }
    }

    /// Usually only the latest movement. Those together with something else add up, like those of `CALayer.move`. None after
    /// a change without one.
    private var movements: [Movement] = []

    var level = 0.0 {
        didSet { if level != oldValue { withoutAnimation { moveFill(with: nil, isJump: false) } } }
    }

    init() {
        shape.lineJoin = .round
        fill.anchorPoint = .zero
        layer.addSublayer(shape)
        layer.addSublayer(fill)
        show(nil, at: place, animated: false, force: true)
    }

    func color(_ color: CGColor, scale: CGFloat) {
        withoutAnimation {
            // Otherwise the symbol is blurry on Retina screens.
            shape.contentsScale = scale
            shape.fillColor = color
            shape.strokeColor = color
            fill.backgroundColor = color
        }
    }

    private func moveFill(with motion: Motion?, since start: Double? = nil, isJump: Bool = true) {
        let size = CGSize(width: place.bar.width * level, height: place.bar.height)
        let radius = min(size.width, size.height) / 2
        if isJump {
            fill.move(to: CGRect(origin: place.bar.origin, size: size), radius: radius, with: motion, since: start)
        } else {
            // While the bar is on its way to another place, the level already follows the finger.
            fill.bounds.size = size
            fill.cornerRadius = radius
        }
    }

    /// Turns into the symbol, or back into the bar if it is nil.
    /// It has motions of its own, unless it has to stay together with something else.
    func show(_ symbol: PlaybackSymbol?, at place: Place, animated: Bool, force: Bool = false, with other: Melting? = nil) {
        guard symbol != self.symbol || place != self.place || force else { return }
        let now = CACurrentMediaTime(), old = target, shown = outline(at: now)
        let isNew = symbol != self.symbol || force, isBar = symbol == nil
        let isFolding = isBar != (self.symbol == nil)
        // The thin bars of the pause symbol would disappear in a bounce.
        let motion = other?.across ?? (isBar ? .unfold : .fold)
        let delay = other.map { max($0.acrossStart - now, 0) } ?? (isFolding && isBar ? Self.unfoldDelay : 0)
        self.symbol = symbol
        self.place = place
        if !animated || other == nil || movements.last.map({ now - $0.start > 1 }) ?? true { movements = [] }
        if animated {
            movements.append(.init(from: movements.isEmpty ? shown : old, to: target, motion: motion, start: now + delay, swings: other != nil))
        }
        withoutAnimation {
            if animated {
                move(from: now, for: motion.response * 1.5 + delay)
            } else {
                shape.removeAllAnimations()
                fill.removeAllAnimations()
            }
            moveFill(with: animated ? motion : nil, since: other?.acrossStart)
            shape.path = target.path
            shape.lineWidth = target.line
            guard isNew else { return }
            fade(shape, to: isBar ? 0.2 : 0.95, for: isBar ? Self.unfoldFade : Self.foldFade, animated: animated)
            fade(fill, to: isBar ? 0.95 : 0, for: Self.unfoldFade, after: isBar ? Self.fillDelay : 0, animated: animated)
        }
    }

    /// Hands over all steps at once. Core Animation can't work them out by itself: it would turn
    /// slanted edges like those of the play symbol into curves.
    private func move(from start: Double, for duration: Double) {
        let count = Int((duration * 60).rounded(.up))
        let steps = (0...count).map { outline(at: start + duration * Double($0) / Double(count)) }
        for (key, values) in [("path", steps.map(\.path) as [Any]), ("lineWidth", steps.map(\.line))] {
            let change = CAKeyframeAnimation(keyPath: key)
            change.values = values
            change.duration = duration
            shape.add(change, forKey: key)
        }
    }

    /// What is on the screen, also in the middle of a movement.
    private func outline(at time: Double) -> Outline {
        guard let first = movements.first else { return target }
        return movements.reduce(first.from) { $0.moved(from: $1.from, to: $1.to, $1.progress(at: time)) }
    }

    private func fade(
        _ layer: CALayer, to opacity: Float, for duration: Double, after delay: Double = 0, animated: Bool
    ) {
        layer.fade(to: opacity, for: animated ? duration : 0, after: delay, opacity > 0.9 ? .easeIn : .easeOut)
    }

    private var target: Outline {
        let center = place.symbol, scale = place.scale
        /// Straight up and down on both sides, measured from the middle of the symbol.
        func piece(_ left: Double, _ leftHeight: Double, _ right: Double, _ rightHeight: Double) -> [CGPoint] {
            [(left, -leftHeight), (right, -rightHeight), (right, rightHeight), (left, leftHeight)]
                .map { CGPoint(x: center.x + $0.0 * scale, y: center.y + $0.1 * scale) }
        }
        switch symbol {
        case nil:
            // Only a line, half of it in each piece.
            let line = place.bar.height, y = place.bar.midY
            let left = place.bar.minX + line / 2, right = place.bar.maxX - line / 2, middle = (left + right) / 2
            func piece(_ left: CGFloat, _ right: CGFloat) -> [CGPoint] {
                [left, right, right, left].map { CGPoint(x: $0, y: y) }
            }
            return Outline(corners: piece(left, middle) + piece(middle, right) + piece(middle, middle), line: line)
        case .pause:
            return Outline(
                corners: piece(-6.2, 7, -2.9, 7) + piece(2.9, 7, 6.2, 7) + piece(4, 0, 4, 0), line: 2 * scale)
        case .play:
            return Outline(
                corners: piece(-5, 7, 1, 3.5) + piece(1, 3.5, 7, 0) + piece(1, 0, 1, 0), line: 2.5 * scale)
        case .either:
            return Outline(
                corners: piece(-13, 7, -1, 0) + piece(4, 7, 6, 7) + piece(11, 7, 13, 7), line: 2 * scale)
        }
    }
}
