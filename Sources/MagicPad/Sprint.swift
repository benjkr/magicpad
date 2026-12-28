import AppKit
import MagicPadCore

/// The two arrows of a skip, which sprint into its direction: they duck, dash out at the front and come back in from behind.
///
/// How they run is a function of the time, which is worked out once per run and handed to Core Animation.
@MainActor
final class Sprint: CALayer {
    /// How much room it has around its middle, for a symbol of the usual size.
    static let room = CGSize(width: 84, height: 44)
    private static let usualSize: CGFloat = 23
    /// From one arrow to the next, and their size. Standing still, they look like Apple's `forward.fill`.
    private static let pitch = 14.6, tall = 18.4, wide = 14.0, corner = 1.7
    /// How long a run takes, until nothing moves anymore.
    private static let length = 0.95
    private static let pictures = 120.0

    private struct Pose {
        var x = 0.0, width = 1.0, height = 1.0, opacity = 1.0

        var transform: CATransform3D { CATransform3DScale(CATransform3DMakeTranslation(x, 0, 0), width, height, 1) }

        func mixed(with other: Pose, _ share: Double) -> Pose {
            func mix(_ from: Double, _ to: Double) -> Double { from + (to - from) * share }
            return Pose(
                x: mix(x, other.x), width: mix(width, other.width), height: mix(height, other.height), opacity: mix(opacity, other.opacity))
        }
    }

    /// The arrows of one direction, each with a trail. Those for the other are the same in a mirror.
    @MainActor
    private final class Runners {
        let layer = CALayer(), arrows: [CAShapeLayer]
        var course: (Double) -> [Pose] = { _ in [] }
        var started = 0.0

        init() {
            arrows = Sprint.poses(0).map { _ in
                let arrow = CAShapeLayer()
                arrow.path = Sprint.triangle
                arrow.fillColor = .white
                arrow.strokeColor = .white
                arrow.lineWidth = 2 * Sprint.corner
                arrow.lineJoin = .round
                return arrow
            }
            for arrow in arrows { layer.addSublayer(arrow) }
        }
    }

    private static let triangle: CGPath = {
        let path = CGMutablePath(), x = wide / 2 - corner, y = tall / 2 - corner
        path.addLines(between: [CGPoint(x: -x, y: -y), CGPoint(x: x, y: 0), CGPoint(x: -x, y: y)])
        path.closeSubpath()
        return path
    }()

    private let track = CALayer(), next = Runners(), previous = Runners()
    private var shown: Runners?

    override init() {
        super.init()
        bounds = CGRect(origin: .zero, size: Self.room)
        track.frame = bounds
        for runners in [next, previous] {
            runners.layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
            runners.layer.opacity = 0
            track.addSublayer(runners.layer)
        }
        previous.layer.transform = CATransform3DMakeScale(-1, 1, 1)
        // Out of sight before the name of the song on the left and the edge on the right.
        let fence = CAGradientLayer()
        fence.frame = bounds
        fence.startPoint = CGPoint(x: 0, y: 0.5)
        fence.endPoint = CGPoint(x: 1, y: 0.5)
        fence.colors = [0, 1, 1, 0].map { NSColor.white.withAlphaComponent($0).cgColor }
        fence.locations = [0.2, 0.29, 0.84, 0.97]
        track.mask = fence
        addSublayer(track)
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }

    /// Only call this without animations.
    func fit(_ size: CGFloat, scale: CGFloat) {
        let share = size / Self.usualSize
        track.transform = CATransform3DMakeScale(share, share, 1)
        for arrow in next.arrows + previous.arrows { arrow.contentsScale = scale }
    }

    /// Runs. During another run in the same direction, it goes on from there, and two very quick ones share one dash.
    /// Only call this without animations.
    func run(_ skip: Skip, after delay: Double) {
        let runners = skip == .next ? next : previous, start = CACurrentMediaTime() + delay
        let old = runners.course, before = start - runners.started
        if shown === runners, before < Self.turn + 0.07 { return }
        var course = Self.poses
        if shown === runners, before < Self.length {
            course = { time in
                let share = Self.ramp(time / 0.09)
                return share >= 1 ? Self.poses(time) : zip(old(before + time), Self.poses(time)).map { $0.mixed(with: $1, share) }
            }
        }
        // At once: both on top of each other look like a star.
        shown?.layer.opacity = 0
        runners.layer.opacity = 1
        shown = runners
        runners.course = course
        runners.started = start

        let poses = (0...Int(Self.length * Self.pictures)).map { course(Double($0) / Self.pictures) }
        for (index, arrow) in runners.arrows.enumerated() {
            let last = poses[poses.count - 1][index]
            arrow.transform = last.transform
            arrow.opacity = Float(last.opacity)
            let changes: [(String, [Any])] = [
                ("transform", poses.map { NSValue(caTransform3D: $0[index].transform) }), ("opacity", poses.map { $0[index].opacity }),
            ]
            for (key, values) in changes {
                let change = CAKeyframeAnimation(keyPath: key)
                change.values = values
                change.duration = Self.length
                change.beginTime = arrow.convertTime(start, from: nil)
                change.fillMode = .backwards
                arrow.add(change, forKey: key)
            }
        }
    }

    // MARK: How they run

    /// When they are out of sight at the front, and go on behind.
    private static let turn = 0.21

    private static func way(_ time: Double) -> Double {
        if time <= 0 { return 0 }
        if time < 0.07 { return -3.5 * sin(time / 0.07 * .pi / 2) }
        if time < turn { return -3.5 + 62 * pow((time - 0.07) / (turn - 0.07), 2) }
        return -56 * (1 - Motion(response: 0.36, damping: 0.74).swing(at: time - turn))
    }

    /// Both arrows, then their trails. The one in front starts first.
    private static func poses(_ time: Double) -> [Pose] {
        (0..<3).flatMap { trail in
            [(-pitch / 2, 0.03), (pitch / 2, 0)].map { home, late in
                let time = time - late - 0.017 * Double(trail)
                // Between two pictures, Core Animation would show them on their way from the front to the back.
                if abs(time - turn) < 1 / pictures { return Pose(x: home + way(time), opacity: 0) }
                let speed = abs(way(time + 0.004) - way(time - 0.004)) / 0.008
                let haste = min(speed / 700, 1), duck = time > 0 && time < 0.14 ? pow(sin(time / 0.14 * .pi), 2) : 0
                return Pose(
                    x: home + way(time), width: 1 + 0.35 * haste - 0.14 * duck, height: 1 - 0.14 * haste + 0.05 * duck,
                    opacity: [1, 0.4 * haste, 0.2 * haste][trail])
            }
        }
    }

    /// From 0 to 1, slow at both ends.
    private static func ramp(_ time: Double) -> Double {
        let part = min(max(time, 0), 1)
        return part * part * (3 - 2 * part)
    }
}
