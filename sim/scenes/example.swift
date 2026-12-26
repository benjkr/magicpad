import AppKit
import SwiftUI

// An example for scenes in Swift: glass that merges, springs added on top of each other, a new text faded in, and a blurred
// backdrop inside a shape that changes in every frame.

private final class Model: ObservableObject { @Published var isOpen = false }

@available(macOS 26.0, *)
private struct Drops: View {
    @ObservedObject var model: Model
    var body: some View {
        GlassEffectContainer(spacing: 40) {
            HStack(spacing: model.isOpen ? 60 : -20) {
                ForEach(["play.fill", "forward.fill"], id: \.self) { name in
                    Image(systemName: name).font(.system(size: 26)).frame(width: 84, height: 84).glassEffect(.regular, in: .circle)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .animation(.spring(duration: 0.7, bounce: 0.35), value: model.isOpen)
    }
}

/// Plain layers: a square moved by two springs that add up, a text that changes with a transition, and a mask moved by a display link.
private final class Layers: NSView {
    let square = CALayer(), text = CATextLayer(), blur = CALayer(), shape = CAShapeLayer()
    private var link: AnyObject?
    private var start = 0.0
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 960, height: 200))
        wantsLayer = true
        square.frame = CGRect(x: 40, y: 60, width: 60, height: 60)
        square.backgroundColor = NSColor.systemOrange.cgColor
        square.cornerRadius = 14
        text.frame = CGRect(x: 380, y: 70, width: 200, height: 40)
        text.string = "Before"
        text.fontSize = 28
        text.alignmentMode = .center
        if let type = NSClassFromString("CABackdropLayer") as? CALayer.Type {
            let backdrop = type.init()
            backdrop.frame = CGRect(x: 0, y: 0, width: 300, height: 160)
            if let filter = (NSClassFromString("CAFilter") as? NSObject.Type)?.perform(NSSelectorFromString("filterWithType:"), with: "gaussianBlur")?
                .takeUnretainedValue() as? NSObject {
                filter.setValue(12, forKey: "inputRadius")
                backdrop.filters = [filter]
            }
            blur.addSublayer(backdrop)
        }
        blur.frame = CGRect(x: 640, y: 10, width: 300, height: 160)
        blur.mask = shape
        layer!.addSublayer(square); layer!.addSublayer(text); layer!.addSublayer(blur)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        guard window != nil, link == nil else { return }
        start = CACurrentMediaTime()
        let link = displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }
    @objc private func tick() {
        let time = CACurrentMediaTime() - start
        simAtOnce { shape.path = CGPath(ellipseIn: CGRect(x: 75 + 70 * sin(time * 4), y: 20, width: 150, height: 120), transform: nil) }
    }
    func move(to x: CGFloat) {
        let spring = CASpringAnimation(keyPath: "position.x")
        spring.mass = 1; spring.stiffness = 170; spring.damping = 14
        spring.fromValue = square.position.x - x
        spring.toValue = 0
        spring.isAdditive = true
        spring.duration = spring.settlingDuration
        simAtOnce { square.position.x = x }
        square.add(spring, forKey: nil)
    }
    func change(to new: String) {
        let fade = CATransition()
        fade.type = .push; fade.subtype = .fromBottom; fade.duration = 0.4
        text.add(fade, forKey: nil)
        text.string = new
    }
}

let scenes: [String: @MainActor (Sim) -> Void] = [
    "example": { sim in
        sim.region = CGRect(x: 480, y: 200, width: 960, height: 540)
        sim.scale = 2
        sim.length = 4
        if #available(macOS 26.0, *) {
            let model = Model()
            sim.show(Drops(model: model), in: CGRect(x: 480, y: 220, width: 960, height: 220))
            sim.at(0.5) { model.isOpen = true }
            sim.at(2.2) { model.isOpen = false }
        }
        let layers = Layers()
        sim.show(layers, in: CGRect(x: 480, y: 500, width: 960, height: 200))
        sim.at(0.5) { layers.move(to: 300) }
        sim.at(0.75) { layers.move(to: 120) }
        sim.at(1) { layers.change(to: "After") }
        sim.at(0.7) { sim.still("open") }
        sim.at(1.15) { sim.still("change") }
    }
]
