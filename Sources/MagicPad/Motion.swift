import AppKit

/// How things on the popup move: like on a spring. A response is about how many seconds it takes. With less damping
/// than 1, it goes a little too far and comes back.
struct Motion {
    var response: Double
    var damping: Double

    /// The bar folds up into a symbol, and comes back.
    static let fold = Motion(response: 0.42, damping: 0.78)
    static let unfold = Motion(response: 0.3, damping: 1)
    /// Out of the notch, and back into it.
    static let open = Motion(response: 0.38, damping: 0.74)
    static let close = Motion(response: 0.34, damping: 1)

    /// How far it would come without going too far, from 0 to 1.
    func progress(at time: Double) -> Double {
        let turns = max(0, time) * 2 * .pi / response
        return 1 - (1 + turns) * exp(-turns)
    }

    fileprivate func spring(_ key: String, _ distance: NSValue, _ nothing: NSValue) -> CAAnimation {
        let spring = CASpringAnimation(keyPath: key)
        let speed = 2 * .pi / response
        spring.mass = 1
        spring.stiffness = speed * speed
        spring.damping = 2 * damping * speed
        spring.fromValue = distance
        spring.toValue = nothing
        spring.isAdditive = true
        spring.duration = spring.settlingDuration
        return spring
    }
}

extension CALayer {
    private static let moves = "move "

    /// Goes to another place, without a motion at once. Movements add up: one that starts during another goes on from
    /// where the layer is just then, with the speed it has. Only call this without animations.
    func move(to frame: CGRect, radius: CGFloat? = nil, with motion: Motion?) {
        let old = (position: position, size: bounds.size, radius: cornerRadius)
        position = CGPoint(
            x: frame.minX + anchorPoint.x * frame.width, y: frame.minY + anchorPoint.y * frame.height)
        bounds.size = frame.size
        if let radius { cornerRadius = radius }
        guard let motion else { return stopMoving() }
        let way = CGPoint(x: old.position.x - position.x, y: old.position.y - position.y)
        let growth = CGSize(width: old.size.width - frame.width, height: old.size.height - frame.height)
        if way != .zero { add(motion, "position", NSValue(point: way), NSValue(point: .zero)) }
        if growth != .zero { add(motion, "bounds.size", NSValue(size: growth), NSValue(size: .zero)) }
        if old.radius != cornerRadius {
            add(motion, "cornerRadius", NSNumber(value: Double(old.radius - cornerRadius)), NSNumber(value: 0))
        }
    }

    func stopMoving() {
        for key in animationKeys() ?? [] where key.hasPrefix(Self.moves) { removeAnimation(forKey: key) }
    }

    private func add(_ motion: Motion, _ key: String, _ distance: NSValue, _ nothing: NSValue) {
        // A name of its own, so that it doesn't replace one that is still going on.
        add(motion.spring(key, distance, nothing), forKey: Self.moves + UUID().uuidString)
    }

    /// Only call this without animations.
    func fade(
        to opacity: Float, for duration: Double, after delay: Double = 0,
        _ timing: CAMediaTimingFunctionName = .easeOut
    ) {
        let old = isOnScreenAlready ? (presentation() ?? self).opacity : self.opacity
        self.opacity = opacity
        guard duration > 0, old != opacity else { return removeAnimation(forKey: "fade") }
        let change = CABasicAnimation(keyPath: "opacity")
        change.fromValue = old
        change.duration = duration
        change.timingFunction = CAMediaTimingFunction(name: timing)
        if delay > 0 {
            change.beginTime = convertTime(CACurrentMediaTime(), from: nil) + delay
            change.fillMode = .backwards
        }
        add(change, forKey: "fade")
    }

    /// A layer that has never been drawn has nothing to say about where it is.
    private var isOnScreenAlready: Bool { presentation() != nil }
}

func withoutAnimation(_ change: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    change()
    CATransaction.commit()
}
