import AppKit

/// How something black hangs from the upper edge of the screen: a card, a drop, or only a bulge that is about to be gone.
struct HangingShape {
    /// Half of its width, and how far down it reaches.
    var half: Double, height: Double
    /// Its lower corners, and how far it flows out into the edge at the top.
    var radius: Double, flare: Double

    /// Always made of the same pieces, so that Core Animation can go from one to another.
    func path(inset: Double = 0) -> CGPath {
        let path = CGMutablePath(), height = max(height - inset, 0), half = max(half - inset, 1)
        // The lower it is, the flatter are its curves.
        let top = min(flare, height * 0.5), corner = min(radius * 1.25, height - top), wide = min(radius * 1.25, half)
        path.move(to: CGPoint(x: -half - flare, y: 0))
        path.addCurve(
            to: CGPoint(x: -half, y: top), control1: CGPoint(x: -half - flare * 0.42, y: 0), control2: CGPoint(x: -half, y: top * 0.42))
        path.addLine(to: CGPoint(x: -half, y: height - corner))
        path.addCurve(
            to: CGPoint(x: -half + wide, y: height), control1: CGPoint(x: -half, y: height - corner * 0.36),
            control2: CGPoint(x: -half + wide * 0.36, y: height))
        path.addLine(to: CGPoint(x: half - wide, y: height))
        path.addCurve(
            to: CGPoint(x: half, y: height - corner), control1: CGPoint(x: half - wide * 0.36, y: height),
            control2: CGPoint(x: half, y: height - corner * 0.36))
        path.addLine(to: CGPoint(x: half, y: top))
        path.addCurve(
            to: CGPoint(x: half + flare, y: 0), control1: CGPoint(x: half, y: top * 0.42), control2: CGPoint(x: half + flare * 0.42, y: 0))
        return path
    }

    /// A drop that has melted into the edge.
    static let gone = HangingShape(half: 26, height: -2, radius: 26, flare: 44)

    /// The width goes a part of the way between two others, and the height another part.
    fileprivate func moved(from old: Self, to new: Self, across: Double, down: Double) -> Self {
        Self(
            half: half + (new.half - old.half) * across, height: height + (new.height - old.height) * down,
            radius: radius + (new.radius - old.radius) * across, flare: flare + (new.flare - old.flare) * across)
    }
}

/// How the popup turns into a drop and back where there is no notch: to the sides and down it moves by different springs, and
/// one of them starts a little later.
struct Melting {
    var across: Motion, down: Motion
    /// When they start.
    var acrossStart: Double, downStart: Double

    /// From a drop to where it would be if it came out of a notch. This adds to the way out of the notch, and is over before that,
    /// so that everything is in its place at the same time as with a notch.
    static func opening(at time: Double) -> Self {
        Self(across: Motion(response: 0.35, damping: 1), down: Motion(response: 0.12, damping: 1), acrossStart: time, downStart: time)
    }

    /// First it draws in from both sides, and then the edge takes it in. Takes as long as going back into a notch.
    static func closing(at time: Double) -> Self {
        Self(across: Motion(response: 0.32, damping: 1), down: Motion(response: 0.29, damping: 1), acrossStart: time, downStart: time + 0.04)
    }

    /// Down only, for what fills the whole popup.
    var straightDown: Self { Self(across: down, down: down, acrossStart: downStart, downStart: downStart) }

    static func together(_ motion: Motion, at time: Double) -> Self {
        Self(across: motion, down: motion, acrossStart: time, downStart: time)
    }
}

/// The black shape behind a popup where there is no notch.
@MainActor
final class MeltingBody {
    private struct Change {
        var from: HangingShape, to: HangingShape, melting: Melting
    }

    /// Goes behind everything, in front of everything, and cuts off everything at the edge.
    let back = CAShapeLayer(), rim = CAShapeLayer(), mask = CAShapeLayer()
    private(set) var shape = HangingShape.gone
    /// Movements add up, like those of `CALayer.move`.
    private var changes: [Change] = []

    init() {
        back.fillColor = .black
        back.shadowRadius = 16
        back.shadowOffset = CGSize(width: 0, height: 7)
        back.shadowOpacity = 0.45
        mask.fillColor = .black
        rim.fillColor = nil
        rim.lineWidth = 1
        rim.strokeColor = NSColor.white.withAlphaComponent(0.16).cgColor
        // Not where it flows into the edge.
        let shade = CAGradientLayer()
        shade.colors = [NSColor.clear.cgColor, NSColor.black.cgColor]
        shade.startPoint = CGPoint(x: 0.5, y: 0)
        shade.endPoint = CGPoint(x: 0.5, y: 1)
        shade.locations = [0.04, 0.095]
        shade.frame = CGRect(x: -500, y: 0, width: 1000, height: 400)
        rim.mask = shade
        set(.gone)
    }

    /// At once. Only call this without animations.
    func set(_ new: HangingShape) {
        shape = new
        changes = []
        for layer in [back, rim, mask] { layer.removeAnimation(forKey: "melt") }
        back.removeAnimation(forKey: "shadow")
        show(new)
    }

    /// Only call this without animations.
    func move(to new: HangingShape, _ melting: Melting?) {
        guard let melting else { return set(new) }
        let now = CACurrentMediaTime()
        if let last = changes.last?.melting, now - max(last.acrossStart, last.downStart) > 1 { changes = [] }
        changes.append(Change(from: shape, to: new, melting: melting))
        shape = new
        show(new)
        let duration = max(
            melting.acrossStart + melting.across.response * 1.6, melting.downStart + melting.down.response * 1.6) - now
        let count = Int((duration * 60).rounded(.up))
        let steps = (0...count).map { shape(at: now + duration * Double($0) / Double(count)) }
        let paths = steps.map { $0.path() }
        run("path", paths, duration, on: back, "melt")
        run("shadowPath", paths, duration, on: back, "shadow")
        run("path", paths, duration, on: mask, "melt")
        run("path", steps.map { $0.path(inset: 0.5) }, duration, on: rim, "melt")
    }

    private func shape(at time: Double) -> HangingShape {
        guard let first = changes.first else { return shape }
        return changes.reduce(first.from) {
            $0.moved(
                from: $1.from, to: $1.to, across: $1.melting.across.swing(at: time - $1.melting.acrossStart),
                down: $1.melting.down.swing(at: time - $1.melting.downStart))
        }
    }

    private func show(_ shape: HangingShape) {
        let path = shape.path()
        back.path = path
        back.shadowPath = path
        mask.path = path
        rim.path = shape.path(inset: 0.5)
    }

    private func run(_ key: String, _ values: [CGPath], _ duration: Double, on layer: CALayer, _ name: String) {
        let change = CAKeyframeAnimation(keyPath: key)
        change.values = values
        change.duration = duration
        layer.add(change, forKey: name)
    }
}
