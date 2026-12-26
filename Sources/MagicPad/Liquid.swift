import AppKit
import SwiftUI

/// A number on a spring.
struct Swing {
    var value: Double
    var goal: Double
    var speed = 0.0
    var motion: Motion

    init(_ value: Double, _ motion: Motion) {
        self.value = value
        goal = value
        self.motion = motion
    }

    var isAtRest: Bool { abs(goal - value) < 0.1 && abs(speed) < 2 }

    mutating func step(by time: Double) {
        let pull = pow(2 * .pi / motion.response, 2), brake = 4 * .pi * motion.damping / motion.response
        var left = time
        while left > 0.000001 {
            let step = min(left, 1.0 / 480)
            speed += (pull * (goal - value) - brake * speed) * step
            value += speed * step
            left -= step
        }
    }

    mutating func jump(to value: Double) { (self.value, goal, speed) = (value, value, 0) }
}

/// The glass of the popup in the corner, which moves like a drop. macOS draws it. This only says where it is, 60 or 120
/// times a second.
///
/// Everything has a speed. So whatever happens in the middle of a movement, it goes on from there, and what gets wider
/// fast gets thinner.
@MainActor
final class Liquid: NSObject {
    let model = LiquidModel()
    /// The right edge, which stays in place when it gets wider.
    private var right = Swing(0, .give)
    private var width = Swing(280, .give)
    private var height = Swing(PopupLayout.pillHeight, .give)
    private var rest = CGRect(x: -280, y: 0, width: 280, height: PopupLayout.pillHeight)
    private var isOpen = false
    /// How much of what is on the glass can be seen, from 0 to 1.
    private(set) var reveal = 0.0
    /// The cover is a little smaller while it is paused.
    var coverSize = Swing(1, .give)

    /// Called after every step.
    var onStep: (() -> Void)?

    /// Only runs while something moves.
    private var ticker: AnyObject?
    private var lastTick = 0.0

    override init() {
        super.init()
        draw()
    }

    var frame: CGRect {
        let across = min(abs(right.speed) / 60, height.value * 0.4), spread = min(max(width.speed / 260, -5), 6)
        let size = CGSize(width: max(width.value + across, 6), height: max(height.value - across * 0.25 - spread, 6))
        return CGRect(x: right.value - size.width, y: rest.midY - size.height / 2, width: size.width, height: size.height)
    }

    /// How far it is from where it belongs.
    var shift: Double { right.value - rest.maxX }

    /// Without a motion, it is there at once.
    func go(to rest: CGRect, _ motion: Motion?) {
        self.rest = rest
        right.goal = rest.maxX
        width.goal = rest.width
        height.goal = rest.height
        if let motion {
            width.motion = motion
        } else {
            right.jump(to: right.goal)
            width.jump(to: width.goal)
            height.jump(to: height.goal)
            reveal = 1
        }
        isOpen = true
        model.show(true)
        start()
    }

    func close() {
        isOpen = false
        model.show(false)
    }

    /// A push, in points per second. The glass gives way and comes back.
    func push(x: Double = 0, width: Double = 0, height: Double = 0) {
        guard isOpen else { return }
        right.speed += x
        self.width.speed += width
        self.height.speed += height
        start()
    }

    // MARK: Moving

    private func start() {
        guard ticker == nil else { return }
        lastTick = CACurrentMediaTime()
        // The first picture doesn't wait for the screen.
        step(by: 1.0 / 120)
        guard let view = model.view else { return }
        if #available(macOS 14.0, *) {
            let link = view.displayLink(target: self, selector: #selector(tick))
            link.add(to: .main, forMode: .common)
            ticker = link
        } else {
            let timer = Timer(timeInterval: 1.0 / 60, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
            RunLoop.main.add(timer, forMode: .common)
            ticker = timer
        }
    }

    func stop() {
        if #available(macOS 14.0, *) { (ticker as? CADisplayLink)?.invalidate() }
        (ticker as? Timer)?.invalidate()
        ticker = nil
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        // After a hiccup, the movement goes on from where it was.
        let isMoving = step(by: min(now - lastTick, 0.04))
        lastTick = now
        if !isMoving { stop() }
    }

    /// Returns whether anything still has to move.
    @discardableResult
    private func step(by time: Double) -> Bool {
        right.step(by: time)
        width.step(by: time)
        height.step(by: time)
        coverSize.step(by: time)
        // Once there is room for it.
        reveal = isOpen && width.value > rest.width * 0.55 ? min(reveal + time / 0.13, 1) : max(reveal - time / 0.07, 0)
        draw()
        onStep?()
        let isDone = right.isAtRest && width.isAtRest && height.isAtRest && abs(coverSize.goal - coverSize.value) < 0.002
            && (reveal == 0 || reveal == 1)
        return !isDone
    }

    private func draw() {
        model.frame = frame
        // Together with the layers on it, and not one picture later.
        model.view?.layoutSubtreeIfNeeded()
    }
}

private extension Motion {
    static let give = Motion(response: 0.33, damping: 0.6)
}

@MainActor
final class LiquidModel: ObservableObject {
    fileprivate weak var view: NSView?
    @Published fileprivate var frame = CGRect.zero
    @Published fileprivate var isShown = false

    fileprivate func show(_ isShown: Bool) { if isShown != self.isShown { self.isShown = isShown } }

    /// `anchor` is where everything is measured from.
    func makeView(size: CGSize, anchor: CGPoint) -> NSView {
        let view = NSHostingView(rootView: LiquidGlass(model: self, anchor: anchor))
        view.sizingOptions = []
        view.frame = CGRect(origin: .zero, size: size)
        self.view = view
        return view
    }
}

private struct LiquidGlass: View {
    @ObservedObject var model: LiquidModel
    let anchor: CGPoint

    var body: some View {
        let shape = Capsule(style: .circular)
        Color.clear
            .panelGlass(in: shape)
            .overlay(GlassRim(shape: shape))
            .frame(width: model.frame.width, height: model.frame.height)
            .offset(x: anchor.x + model.frame.minX, y: anchor.y + model.frame.minY)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // Every step is drawn as it is. Only the two below take time.
            .transaction { $0.animation = nil }
            .opacity(model.isShown ? 1 : 0)
            .scaleEffect(model.isShown ? 1 : 0.94, anchor: .topTrailing)
            // Quick to appear, so that it feels connected to the finger.
            .animation(.easeOut(duration: model.isShown ? 0.1 : 0.25), value: model.isShown)
    }
}
