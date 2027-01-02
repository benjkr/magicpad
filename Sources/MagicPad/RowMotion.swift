import AppKit
import MagicPadCore

func withoutAnimation(_ change: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    change()
    CATransaction.commit()
}

/// Calls back for every picture on the screen, as long as something moves.
@MainActor
final class Ticker: NSObject {
    private weak var view: NSView?
    private let step: (Double) -> Bool
    /// At most so many pictures a second, or as many as the screen shows.
    private let rate: Float?
    private var link: AnyObject?
    private var last = 0.0
    private var isFirst = true

    /// `step` gets the seconds since the last time, and returns whether anything still has to move.
    init(for view: NSView, rate: Float? = nil, step: @escaping (Double) -> Bool) {
        self.view = view
        self.rate = rate
        self.step = step
    }

    func start() {
        guard link == nil, let view else { return }
        last = CACurrentMediaTime()
        isFirst = true
        if #available(macOS 14.0, *) {
            let link = view.displayLink(target: self, selector: #selector(tick))
            if let rate { link.preferredFrameRateRange = CAFrameRateRange(minimum: rate / 2, maximum: rate, preferred: rate) }
            link.add(to: .main, forMode: .common)
            self.link = link
        } else {
            let timer = Timer(timeInterval: 1.0 / 60, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
            RunLoop.main.add(timer, forMode: .common)
            link = timer
        }
    }

    func stop() {
        if #available(macOS 14.0, *) { (link as? CADisplayLink)?.invalidate() }
        (link as? Timer)?.invalidate()
        link = nil
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        // After a hiccup, the movement goes on from where it was.
        let isMoving = step(min(now - last, 0.05))
        if let view, PerformanceRecorder.shared.isMeasuring {
            var wanted = 1.0 / 60
            if #available(macOS 14.0, *), let link = link as? CADisplayLink { wanted = link.targetTimestamp - link.timestamp }
            // The first one comes whenever the screen is ready.
            PerformanceRecorder.shared.moved(view, for: CACurrentMediaTime() - now, isLate: !isFirst && now - last > wanted * 1.6)
        }
        isFirst = false
        last = now
        // The next movement of the finger starts it again.
        if !isMoving { stop() }
    }
}

/// How big each thing in a row is, and how far the glass gives at the end of it.
struct RowMotion {
    /// Past the end, the glass gives a little and comes back.
    private(set) var push = 0.0
    /// How much bigger the chosen one is. The others go back to their size from there.
    private(set) var swelling: [Follower] = []

    /// Everything goes straight to its place.
    mutating func reset(count: Int, chosen: Int) {
        push = 0
        swelling = (0..<count).map {
            var one = Follower(stiffness: 640, damping: 26)
            one.snap(to: $0 == chosen ? 1 : 0)
            return one
        }
    }

    mutating func push(by past: Double) { push = min(max(push + past * 0.9, -1), 1) }

    var isMoving: Bool { abs(push) > 0.01 || swelling.contains(where: \.isMoving) }

    mutating func step(by time: Double, chosen: Int) {
        push *= exp(-time * 11)
        for index in swelling.indices {
            swelling[index].goal = index == chosen ? 1 : 0
            swelling[index].step(by: time)
        }
    }
}

/// Goes after a goal like something on a spring.
struct Follower {
    private(set) var value = 0.0
    var goal = 0.0
    private var spring = Spring()
    private let stiffness: Double, damping: Double

    init(stiffness: Double, damping: Double) {
        self.stiffness = stiffness
        self.damping = damping
    }

    var isMoving: Bool { !spring.isAtRest(within: 0.002) || value != goal }

    mutating func snap(to new: Double) {
        spring = Spring()
        goal = new
        value = new
    }

    mutating func step(by time: Double) {
        guard isMoving else { return }
        spring.set(distance: value - goal, stiffness: stiffness, damping: damping)
        value = goal + spring.step(by: time)
        if spring.isAtRest(within: 0.002) { value = goal }
    }
}
