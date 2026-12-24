import AppKit
import SwiftUI

/// Where a part of the scene is, how large, and how visible.
struct Placement {
    /// Counted from the top left of the screen.
    var center: CGPoint
    var scaleX: CGFloat = 1
    var scaleY: CGFloat = 1
    var opacity: Double = 1

    init(_ center: CGPoint, scale: CGFloat = 1, opacity: Double = 1) {
        self.center = center
        scaleX = scale
        scaleY = scale
        self.opacity = opacity
    }
}

/// Shows parts that fly between their place in the window and their place in full screen.
///
/// Every part is drawn only once. The system gets the whole movement up front and carries it out by
/// itself, at the full speed of the display, so it stays smooth whatever MagicPad is doing.
@MainActor
final class Stage: NSView {
    enum Fade {
        /// Along with the movement.
        case along
        /// For things that only belong to one of the two sizes: gone soon after leaving it.
        case quick
    }

    /// Where the part is drawn, in the window, and in full screen.
    typealias Placements = (drawn: CGPoint, small: Placement, big: Placement)

    private struct Part {
        let view: NSView
        let fade: Fade
        let placements: () -> Placements
    }

    private var parts: [Part] = []

    /// Adds a part on top. The view gets the whole screen and puts itself where it is drawn.
    func add(_ view: some View, fade: Fade = .along, placements: @escaping () -> Placements) {
        let host = NSHostingView(rootView: view.ignoresSafeArea())
        host.sizingOptions = []
        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        host.wantsLayer = true
        addSubview(host)
        parts.append(Part(view: host, fade: fade, placements: placements))
    }

    func show(isExpanded: Bool, animated: Bool) {
        let animated = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for part in parts {
            guard let layer = part.view.layer else { continue }
            let (drawn, small, big) = part.placements()
            let place = isExpanded ? big : small

            let move = animated ? Self.spring(isExpanded) : CABasicAnimation()
            move.toValue = transform(of: layer, from: drawn, to: place)
            run(move, on: layer, key: "transform", current: layer.presentation()?.transform, animated: animated)

            let fade: CABasicAnimation
            switch part.fade {
            case .along where animated:
                fade = Self.spring(isExpanded)
            case .quick where animated:
                fade = CABasicAnimation()
                fade.duration = place.opacity > 0 ? 0.25 : 0.12
                fade.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + (place.opacity > 0 ? 0.15 : 0)
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            default:
                fade = CABasicAnimation()
            }
            fade.toValue = place.opacity
            run(fade, on: layer, key: "opacity", current: layer.presentation()?.opacity, animated: animated)
        }
    }

    private static func spring(_ isExpanded: Bool) -> CASpringAnimation {
        let response = isExpanded ? 0.6 : SceneLayout.shrinkTime * 0.75
        let damping = isExpanded ? 0.8 : 1.0
        let spring = CASpringAnimation()
        spring.mass = 1
        spring.stiffness = pow(2 * .pi / response, 2)
        spring.damping = 4 * .pi * damping / response
        spring.duration = spring.settlingDuration
        return spring
    }

    /// The animation also holds the result afterwards, because AppKit resets a view's own layer.
    private func run(
        _ animation: CABasicAnimation, on layer: CALayer, key: String, current: Any?, animated: Bool
    ) {
        animation.keyPath = key
        animation.fromValue = animated ? current ?? animation.toValue : animation.toValue
        animation.fillMode = .both
        animation.isRemovedOnCompletion = false
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        layer.add(animation, forKey: key)
    }

    private func transform(of layer: CALayer, from drawn: CGPoint, to place: Placement) -> CATransform3D {
        // Layers count from the bottom.
        let from = CGPoint(x: drawn.x, y: bounds.height - drawn.y)
        let to = CGPoint(x: place.center.x, y: bounds.height - place.center.y)
        let pivot = layer.position
        let x = to.x - pivot.x - place.scaleX * (from.x - pivot.x)
        let y = to.y - pivot.y - place.scaleY * (from.y - pivot.y)
        return CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), place.scaleX, place.scaleY, 1)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
