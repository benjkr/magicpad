import AppKit

/// White dots below the icon of an app that has several windows, one for each. With more than fit, the last ones get
/// smaller and smaller.
final class WindowDots: CALayer {
    private static let size: CGFloat = 4.5, step: CGFloat = 8, most = 6
    private var count = 0
    /// White can't be seen on light glass, so there they are dark, like the names.
    var isDark = true {
        didSet { sublayers?.forEach { $0.backgroundColor = color } }
    }

    private var color: CGColor { isDark ? .white : CGColor(gray: 0, alpha: 0.8) }

    /// They get smaller together with the icon. Only call this without animations.
    func show(_ new: Int, scale: CGFloat) {
        transform = CATransform3DMakeScale(scale, scale, 1)
        guard new != count else { return }
        count = new
        // One window is nothing special. Then the old ones stay in place while they fade out.
        if new > 1 {
            let dots = min(new, Self.most)
            sublayers?.forEach { $0.removeFromSuperlayer() }
            for index in 0..<dots {
                let left = dots - 1 - index
                let side = Self.size * (new > dots && left < 2 ? [0.45, 0.7][left] : 1)
                let dot = CALayer()
                dot.bounds.size = CGSize(width: side, height: side)
                dot.position.x = (CGFloat(index) - CGFloat(dots - 1) / 2) * Self.step
                dot.cornerRadius = side / 2
                dot.backgroundColor = color
                addSublayer(dot)
            }
        }
        let goal: Float = new > 1 ? 1 : 0
        guard opacity != goal else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = opacity
        fade.duration = 0.15
        add(fade, forKey: "fade")
        opacity = goal
    }
}
