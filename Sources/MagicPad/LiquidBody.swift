import AppKit
import MagicPadCore

/// Glass in the shape of several boxes that flow together, see `LiquidOutline`.
///
/// Apple's glass can do that too, but every new size of it takes several milliseconds. This changes its shape for every
/// picture on the screen without that: the blur stays as it is, and only the line around it is new.
final class LiquidBody: NSView {
    enum Kind {
        /// What other things are on, like the songs of the queue.
        case ground
        /// Lies on the ground, around the chosen one. Its edge catches more light, and it is brighter.
        case drop
    }

    private let kind: Kind
    private let blur: BlurView
    private let tint = CALayer()
    private let shape = CAShapeLayer()
    /// The light that catches the edge, like `GlassRim`.
    private let light = CAGradientLayer()
    private let edge = CAShapeLayer()
    /// Keeps the edge visible on white.
    private let shade = CAShapeLayer()
    /// Light that gets weaker from the edge inward, as if the drop were round. Only for a drop.
    private let depth = stride(from: 30.0, to: 4, by: -4).map { width in
        let line = CAShapeLayer()
        line.fillColor = nil
        line.lineWidth = width
        return line
    }
    private var shown: [LiquidBox] = []
    /// The line around all of it, for what else has this shape.
    private(set) var outline: CGPath?

    var isDark = true {
        didSet { updateColors() }
    }

    init(_ kind: Kind) {
        self.kind = kind
        blur = kind == .ground ? BlurView(radius: 24, saturation: 1.8) : BlurView(radius: 5, saturation: 1.5)
        super.init(frame: .zero)
        wantsLayer = true
        let glass = NSView()
        glass.wantsLayer = true
        glass.autoresizingMask = [.width, .height]
        blur.autoresizingMask = [.width, .height]
        glass.addSubview(blur)
        glass.layer?.mask = shape
        let front = NSView()
        front.wantsLayer = true
        front.autoresizingMask = [.width, .height]
        addSubview(glass)
        addSubview(front)
        // Above the blur, whose view puts its own layer in place.
        blur.layer?.addSublayer(tint)
        tint.zPosition = 1
        if kind == .drop {
            for line in depth {
                line.zPosition = 2
                blur.layer?.addSublayer(line)
            }
        }
        for line in [shade, edge] { line.fillColor = nil }
        shade.lineWidth = 2
        edge.lineWidth = 2
        edge.strokeColor = .black
        light.mask = edge
        front.layer?.addSublayer(shade)
        front.layer?.addSublayer(light)
        updateColors()
    }

    required init?(coder: NSCoder) { nil }

    private func updateColors() {
        let bright = kind == .drop
        if bright {
            tint.backgroundColor = NSColor(white: 1, alpha: isDark ? 0.1 : 0.5).cgColor
        } else {
            let opacity = BlurView.isAvailable ? 0.46 : 0.86
            tint.backgroundColor = NSColor(white: isDark ? 0.1 : 0.97, alpha: opacity).cgColor
        }
        for line in depth { line.strokeColor = NSColor.white.withAlphaComponent(isDark ? 0.017 : 0.07).cgColor }
        light.colors = (bright ? [0.8, 0.26, 0.2, 0.55] : [0.55, 0.16, 0.14, 0.42])
            .map { NSColor.white.withAlphaComponent(isDark ? $0 : min($0 * 1.6, 1)).cgColor }
        shade.strokeColor = NSColor.black.withAlphaComponent(isDark ? (bright ? 0.22 : 0.3) : 0.16).cgColor
    }

    override func layout() {
        super.layout()
        withoutAnimation {
            for layer in [tint, light, edge, shade, shape] + depth as [CALayer] { layer.frame = bounds }
        }
    }

    /// Only call this without animations.
    func flow(around new: [LiquidBox]) {
        guard new != shown else { return }
        shown = new
        let path = CGMutablePath()
        // The curves of a drop are tighter.
        let lines = LiquidOutline.lines(around: new, blend: 14, step: kind == .drop ? 2.5 : 3)
        for line in lines {
            path.addLines(between: line.map { CGPoint(x: $0.x, y: $0.y) })
            path.closeSubpath()
        }
        outline = path
        for layer in [shape, edge, shade] + (kind == .drop ? depth : []) { layer.path = path }
        // The light comes from above whatever there is.
        guard bounds.height > 0 else { return }
        let box = path.boundingBox
        light.locations = [0, 0.3, 0.7, 1]
        light.startPoint = CGPoint(x: 0.5, y: box.maxY / bounds.height)
        light.endPoint = CGPoint(x: 0.5, y: box.minY / bounds.height)
    }
}
