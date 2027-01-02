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
    /// Cuts off what is in it. It is only as large as what can be seen, because everything in it is blurred for every picture on the screen.
    private let pane = CALayer()
    private let tint = CALayer()
    private let shape = CAShapeLayer()
    /// The light that catches the edge, like `GlassRim`.
    private let light = CAGradientLayer()
    private let edge = CAShapeLayer()
    /// The same light around a single box, as a picture that is only stretched to both sides: the mask above takes a picture as large as
    /// all of it, and that again for every picture on the screen.
    private let ring = CALayer()
    /// What it was drawn for.
    private var drawn: [CGFloat] = []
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
        glass.layer = CALayer()
        glass.wantsLayer = true
        glass.autoresizingMask = [.width, .height]
        glass.layer?.addSublayer(pane)
        pane.addSublayer(blur.backdrop)
        let front = NSView()
        front.wantsLayer = true
        front.autoresizingMask = [.width, .height]
        addSubview(glass)
        addSubview(front)
        pane.addSublayer(tint)
        if kind == .drop { for line in depth { pane.addSublayer(line) } }
        for line in [shade, edge] { line.fillColor = nil }
        shade.lineWidth = 2
        edge.lineWidth = 2
        edge.strokeColor = .black
        light.mask = edge
        front.layer?.addSublayer(shade)
        front.layer?.addSublayer(light)
        front.layer?.addSublayer(ring)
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
        if shown.count == 1, let outline { drawRing(around: outline.boundingBox, radius: pane.cornerRadius) }
    }

    override func layout() {
        super.layout()
        withoutAnimation {
            for layer in [light, edge, shade, shape] + depth as [CALayer] { layer.frame = bounds }
        }
    }

    /// Only call this without animations.
    func flow(around new: [LiquidBox]) {
        guard new != shown else { return }
        shown = new
        // A single one is just a box with round corners, which Core Animation cuts off by itself. A mask would have to be drawn into a
        // picture of its own first, and everything in it into another one.
        let isSingle = new.count == 1, radius = isSingle ? Self.radius(of: new[0]) : 0
        let path = isSingle ? Self.path(around: new[0]) : path(around: new)
        outline = path
        for layer in [edge, shade] + (kind == .drop ? depth : []) { layer.path = path }
        let box = path.boundingBox
        pane.isHidden = box.isEmpty
        ring.isHidden = box.isEmpty || !isSingle
        light.isHidden = isSingle
        guard !box.isEmpty else { return }
        pane.frame = box
        pane.bounds.origin = box.origin
        pane.masksToBounds = isSingle
        pane.cornerRadius = radius
        shape.path = isSingle ? nil : path
        pane.mask = isSingle ? nil : shape
        tint.frame = box
        // The blur at its edges needs what is around them.
        let near = box.insetBy(dx: -3 * blur.radius, dy: -3 * blur.radius).intersection(bounds)
        blur.backdrop.isHidden = near.isEmpty
        if !near.isEmpty { blur.backdrop.frame = near.integral }
        // The light comes from above whatever there is.
        if isSingle { return drawRing(around: box, radius: radius) }
        guard bounds.height > 0 else { return }
        light.locations = Self.stops.map { NSNumber(value: $0) }
        light.startPoint = CGPoint(x: 0.5, y: box.maxY / bounds.height)
        light.endPoint = CGPoint(x: 0.5, y: box.minY / bounds.height)
    }

    private static let stops = [0, 0.3, 0.7, 1]

    private func drawRing(around box: CGRect, radius: CGFloat) {
        let scale = window?.backingScaleFactor ?? 2, width = min(2 * radius + 5, box.width + 2)
        let size = CGSize(width: (width * scale).rounded(.up), height: ((box.height + 2) * scale).rounded(.up))
        // Its lower edge, where the picture starts.
        ring.frame = CGRect(x: box.minX - 1, y: box.minY - 1, width: box.width + 2, height: size.height / scale)
        // While it only moves, the picture stays the same.
        let new = [width, box.height, radius, scale, isDark ? 1 : 0]
        guard drawn != new, let colors = light.colors, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: Self.stops.map { CGFloat($0) }),
              let context = CGContext(
                data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return }
        drawn = new
        context.scaleBy(x: scale, y: scale)
        let inner = CGRect(x: 1, y: 1, width: size.width / scale - 2, height: box.height)
        // Core Graphics ends the program if it is more than half of a side, even by a rounding error.
        let corner = min(radius, inner.width / 2, inner.height / 2)
        context.addPath(CGPath(roundedRect: inner, cornerWidth: corner, cornerHeight: corner, transform: nil))
        context.setLineWidth(2)
        context.replacePathWithStrokedPath()
        context.clip()
        context.drawLinearGradient(
            gradient, start: CGPoint(x: 0, y: box.height + 1), end: CGPoint(x: 0, y: 1), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ring.contents = context.makeImage()
        ring.contentsScale = scale
        ring.contentsCenter = CGRect(x: 0.5, y: 0, width: 0, height: 1)
    }

    /// `LiquidOutline` makes corners a little rounder. They are the same here, so that they don't jump when a second box comes.
    private static func radius(of box: LiquidBox) -> Double { min(box.radius + 0.75, box.halfWidth, box.halfHeight) }

    private static func path(around box: LiquidBox) -> CGPath {
        let frame = CGRect(x: box.x - box.halfWidth, y: box.y - box.halfHeight, width: box.halfWidth * 2, height: box.halfHeight * 2)
        return CGPath(roundedRect: frame, cornerWidth: radius(of: box), cornerHeight: radius(of: box), transform: nil)
    }

    private func path(around boxes: [LiquidBox]) -> CGPath {
        let path = CGMutablePath()
        // The curves of a drop are tighter.
        for line in LiquidOutline.lines(around: boxes, blend: 14, step: kind == .drop ? 2.5 : 3) {
            path.addLines(between: line.map { CGPoint(x: $0.x, y: $0.y) })
            path.closeSubpath()
        }
        return path
    }
}
