import AppKit
import MagicPadCore
import SwiftUI

/// The popup while a finger goes through the apps: a row with their icons at the bottom of the screen, and above it the
/// name of the chosen one. If the finger goes from right to left, so does the row.
///
/// The row is drawn while the finger still rests. From then on, only layers and one small piece of glass move. Having
/// SwiftUI go over the whole popup for every app took far longer than switching to it.
@MainActor
final class AppRow: NSObject {
    private let panel: NSPanel
    private let content = AppRowContent()
    /// What the row was drawn for, starting with the app where the user was.
    private var ids: [pid_t] = []
    private var isShown = false

    override init() {
        panel = GlassPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        super.init()
        panel.contentView = content
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.alphaValue = 0
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    }

    /// Draws the popup once without showing it, because the first time takes longest.
    func warmUp() {
        prepare([])
        perform(#selector(close), with: nil, afterDelay: 0.5)
    }

    /// Gets the popup ready, still invisible, so that it can appear at once. `hide()` puts it away again.
    func prepare(_ entries: [AppSwitcher.Entry]) {
        // The previous one may still be there. Then it changes when the finger moves.
        guard !isShown else { return }
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        draw(entries)
        panel.orderFrontRegardless()
    }

    /// Call this with every movement of the finger.
    func show(_ entries: [AppSwitcher.Entry], _ reach: Reach) {
        guard entries.indices.contains(reach.choice.index) else { return }
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        // Another slide can start while the popup is still there. In a new row, the glass starts where it belongs.
        let isNew = !entries.elementsEqual(ids) { $0.app.id == $1 }
        if isNew { draw(entries) }
        content.show(reach, isNew: isNew || !isShown)
        if !panel.isVisible { panel.orderFrontRegardless() }
        guard !isShown else { return }
        isShown = true
        fade(to: 1, for: 0)
    }

    /// Lingers for a moment and fades out.
    func hide() {
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        content.letGo()
        if isShown { perform(#selector(fadeOut), with: nil, afterDelay: 0.45) } else { close() }
    }

    @objc private func fadeOut() {
        isShown = false
        fade(to: 0, for: 0.25)
        perform(#selector(close), with: nil, afterDelay: 0.3)
    }

    @objc private func close() {
        content.stop()
        panel.orderOut(nil)
    }

    /// Also stops a fade that is still going on.
    private func fade(to opacity: Double, for duration: Double) {
        NSAnimationContext.runAnimationGroup {
            $0.duration = duration
            $0.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = opacity
        }
    }

    /// The panel goes across the whole screen, so that it never has to change its size for another row.
    private func draw(_ entries: [AppSwitcher.Entry]) {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
        else { return }
        let visible = screen.visibleFrame
        let frame = NSRect(x: visible.minX, y: visible.minY + 14, width: visible.width, height: AppRowContent.height)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        ids = entries.map(\.app.id)
        content.draw(entries.map { AppSwitcher.shared.icon(of: $0.app) }, names: entries.map(\.app.name))
    }
}

/// The popup's glass with the icons on it. A second piece of glass holds on to the chosen icon and stretches with
/// the finger toward the next one, until it lets go and snaps over. All icons are always in front of it: one that went
/// below it when another is chosen would blur from one moment to the next.
@MainActor
private final class AppRowContent: NSView {
    /// With room around the glass for its shadow.
    static let height: CGFloat = 170
    private static let icon: CGFloat = 58, gap: CGFloat = 8, margin: CGFloat = 6

    private let plate = NSHostingView(rootView: AppRowGlass(size: .zero, radius: 0))
    private let drop = GlassDrop()
    private let front = NSView()
    /// Moves along with the glass. The names in it stay where they are.
    private let nameplate = NSView()
    /// One for each app, drawn while the finger rests: a new size of Apple's glass takes milliseconds.
    private var names: [String: NSHostingView<AppRowName>] = [:]
    private var texts: [String] = []
    private var icons: [CALayer] = []
    private var cell: CGFloat = 0

    /// Where the finger is. Nil when it has lifted.
    private var finger: Reach?
    private var choice = Choice(index: 0, count: 1)
    /// The left and the right edge of the glass. What they still have to catch up with after a jump.
    private var edges = [Spring(), Spring()]
    private var target: (place: Double, isHeld: Bool, left: CGFloat, right: CGFloat)?
    /// Past the end, the glass gives a little and comes back.
    private var push = 0.0
    /// How much bigger the chosen icon is. The others go back to their size from there.
    private var swelling: [Double] = []

    /// Only runs while something moves.
    private var ticker: AnyObject?
    private var lastTick = 0.0

    init() {
        super.init(frame: .zero)
        plate.sizingOptions = []
        for view in [plate, drop, front, nameplate] as [NSView] {
            if view != drop { view.autoresizingMask = [.width, .height] }
            addSubview(view)
        }
        front.wantsLayer = true
        nameplate.wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        withoutAnimation { drop.isDark = isDark }
    }

    // MARK: A new row

    func draw(_ images: [CGImage?], names texts: [String]) {
        stop()
        // With many apps, they get smaller.
        let full = Self.icon + 2 * Self.gap
        cell = min(full, (bounds.width * 0.9 - 2 * Self.margin) / CGFloat(max(images.count, 1)))
        let size = CGSize(width: cell * CGFloat(max(images.count, 1)) + 2 * Self.margin, height: cell + 2 * Self.margin)
        let radius = GlassDrop.radius(cell: cell) + Self.margin
        if plate.rootView.size != size { plate.rootView = AppRowGlass(size: size, radius: radius) }
        choice = Choice(index: 0, count: max(images.count, 1))
        withoutAnimation {
            while icons.count > images.count { icons.removeLast().removeFromSuperlayer() }
            while icons.count < images.count {
                let icon = CALayer()
                icon.contentsGravity = .resizeAspect
                icon.minificationFilter = .trilinear
                icons.append(icon)
                front.layer?.addSublayer(icon)
            }
            let side = cell * Self.icon / full
            for (icon, image) in zip(icons, images) {
                icon.contents = image
                icon.bounds.size = CGSize(width: side, height: side)
            }
            drop.draw(cell: cell)
            drop.isDark = isDark
            draw(texts)
        }
        reset()
        step(by: 0)
    }

    /// Everything goes straight to its place.
    private func reset() {
        edges = [Spring(), Spring()]
        target = nil
        push = 0
        swelling = icons.indices.map { $0 == choice.index ? 1 : 0 }
    }

    /// The order changes with every switch, but only an app that has just been opened needs a new name.
    private func draw(_ new: [String]) {
        texts = new
        for (text, name) in names where !new.contains(text) {
            name.removeFromSuperview()
            names[text] = nil
        }
        for text in new where names[text] == nil {
            let name = NSHostingView(rootView: AppRowName(text: text))
            name.sizingOptions = []
            name.frame = nameplate.bounds
            name.autoresizingMask = [.width, .height]
            names[text] = name
            nameplate.addSubview(name)
        }
        showName()
    }

    private func showName() {
        for (text, name) in names { name.alphaValue = texts.indices.contains(choice.index) && texts[choice.index] == text ? 1 : 0 }
    }

    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    /// The bottom of the row, so that it is in the middle of the panel together with the name.
    private var bottom: CGFloat {
        ((bounds.height - cell - 2 * Self.margin - AppRowName.gap - AppRowName.height) / 2).rounded()
    }

    // MARK: Following the finger

    func show(_ reach: Reach, isNew: Bool) {
        // The finger rests.
        guard isNew || reach != finger || reach.past != 0 else { return }
        let isTurned = reach.choice.isReversed != choice.isReversed
        let isSwitched = isNew || isTurned || reach.choice.index != choice.index
        finger = reach
        choice = reach.choice
        if isSwitched { withoutAnimation { showName() } }
        push = min(max(push + reach.past * 0.9, -1), 1)
        if isNew || isTurned { reset() }
        // The first picture doesn't wait for the screen.
        if isSwitched { step(by: 0) }
        start()
    }

    /// The glass settles on the chosen icon.
    func letGo() {
        guard finger != nil else { return }
        finger = nil
        start()
    }

    private func start() {
        guard ticker == nil else { return }
        lastTick = CACurrentMediaTime()
        if #available(macOS 14.0, *) {
            let link = displayLink(target: self, selector: #selector(tick))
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
        let isMoving = step(by: min(now - lastTick, 0.05))
        lastTick = now
        // The next movement of the finger starts it again.
        if !isMoving { stop() }
    }

    /// Returns whether anything still has to move.
    @discardableResult
    private func step(by time: Double) -> Bool {
        guard icons.indices.contains(choice.index) else { return false }
        let place = Double(choice.place)
        // Less than 0 if the finger is on the way to the one on the left.
        let lean = finger.map { $0.position - place - 0.5 } ?? 0
        let new = (place: place, isHeld: finger != nil, left: x(place + min(lean, 0)), right: x(place + 1 + max(lean, 0)))
        // With the finger, it moves exactly. It jumps to another app, and back when the finger lifts.
        if let target, target.place != new.place || target.isHeld != new.isHeld {
            // The edge in front is quick, the one behind follows and wobbles a little.
            edges[0].jump(by: target.left - new.left, isInFront: new.place < target.place)
            edges[1].jump(by: target.right - new.right, isInFront: new.place > target.place)
        }
        target = new
        push *= exp(-time * 11)
        for index in swelling.indices {
            let goal = index == choice.index ? 1.0 : 0
            swelling[index] += (goal - swelling[index]) * (1 - exp(-time * 26))
            if abs(goal - swelling[index]) < 0.004 { swelling[index] = goal }
        }
        let give = push * 9 * cell / (Self.icon + 2 * Self.gap)
        let left = new.left + edges[0].step(by: time) + (give < 0 ? give : give * 0.35)
        let right = new.right + edges[1].step(by: time) + (give > 0 ? give : give * 0.35)
        withoutAnimation { moveGlass(left: left, right: right) }
        return abs(push) > 0.01 || edges.contains { !$0.isAtRest } || swelling.contains { $0 != 0 && $0 != 1 }
    }

    private func moveGlass(left: CGFloat, right: CGFloat) {
        let y = bottom + Self.margin + cell / 2
        let width = max(right - left, cell * 0.5), stretch = width / cell
        // What gets longer gets thinner.
        let height = cell * min(max(1 - (stretch - 1) * 0.17, 0.86), 1.05)
        drop.stretch(to: CGRect(x: left, y: y - height / 2, width: width, height: height))
        // On whole points, so that the text stays sharp.
        nameplate.layer?.transform = CATransform3DMakeTranslation(
            ((left + right) / 2 - bounds.midX).rounded(),
            (bottom + 2 * Self.margin + cell + AppRowName.gap + AppRowName.height / 2 - bounds.midY).rounded(), 0)
        for (index, icon) in icons.enumerated() {
            let swelling = swelling[index]
            let middle = x(Double(choice.isReversed ? icons.count - 1 - index : index) + 0.5)
            // The chosen one leans a little along with the glass.
            icon.position = CGPoint(x: middle + swelling * ((left + right) / 2 - middle) * 0.22, y: y)
            let scale = 1 + 0.06 * swelling
            icon.transform = CATransform3DMakeScale(scale, scale, 1)
        }
    }

    /// Where a place in the row is. 0 is the left edge of the first icon's cell.
    private func x(_ place: Double) -> CGFloat { bounds.midX + (CGFloat(place) - CGFloat(icons.count) / 2) * cell }

    private func withoutAnimation(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}

/// What is left of a jump, on its way to 0.
private struct Spring {
    private var stiffness = 700.0, damping = 34.0, distance = 0.0, speed = 0.0

    var isAtRest: Bool { abs(distance) < 0.1 && abs(speed) < 2 }

    mutating func jump(by distance: Double, isInFront: Bool) {
        self.distance += distance
        stiffness = isInFront ? 1900 : 620
        damping = isInFront ? 66 : 32
    }

    mutating func step(by time: Double) -> Double {
        var left = time
        while left > 0.000001 {
            let step = min(left, 1.0 / 240)
            speed += (-stiffness * distance - damping * speed) * step
            distance += speed * step
            left -= step
        }
        return distance
    }
}

/// Liquid Glass, and before macOS 26 a light that lets what is below it shine through.
///
/// It keeps its size, and Core Animation stretches it. Each new size of Apple's glass takes several milliseconds.
private final class GlassDrop: NSView {
    private var glass: NSView?
    private let rim = CAGradientLayer()
    private let line = CALayer()
    private let rimView = NSView()

    var isDark = true {
        didSet { updateColors() }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .clear
            addSubview(glass)
            self.glass = glass
        }
        #endif
        rimView.wantsLayer = true
        addSubview(rimView)
        // The light that catches the top and bottom edge, like `GlassRim`.
        rim.locations = [0, 0.35, 0.65, 1]
        rim.startPoint = CGPoint(x: 0.5, y: 1)
        rim.endPoint = CGPoint(x: 0.5, y: 0)
        line.borderWidth = 1
        line.borderColor = .black
        line.cornerCurve = .continuous
        rim.mask = line
        rimView.layer?.addSublayer(rim)
        updateColors()
    }

    required init?(coder: NSCoder) { nil }

    private func updateColors() {
        let color = isDark ? NSColor.white : .black
        rim.colors = [0.55, 0.16, 0.16, 0.4].map { color.withAlphaComponent(isDark ? $0 : $0 * 0.5).cgColor }
        layer?.backgroundColor = glass == nil ? color.withAlphaComponent(0.17).cgColor : nil
    }

    static func radius(cell: CGFloat) -> CGFloat { cell * 0.29 }

    /// Between its shortest and its longest, so that its corners never get far out of shape.
    func draw(cell: CGFloat) {
        let size = CGSize(width: cell * 1.15, height: cell), radius = Self.radius(cell: cell)
        guard frame.size != size else { return }
        layer?.transform = CATransform3DIdentity
        frame = CGRect(origin: .zero, size: size)
        for view in subviews { view.frame = bounds }
        rim.frame = bounds
        line.frame = bounds
        line.cornerRadius = radius
        layer?.cornerRadius = radius
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { (glass as? NSGlassEffectView)?.cornerRadius = radius }
        #endif
    }

    /// Only call this without animations.
    func stretch(to place: CGRect) {
        guard let layer, bounds.width > 0 else { return }
        let scale = CGSize(width: place.width / bounds.width, height: place.height / bounds.height)
        // Wherever AppKit put the point that stays in place.
        let anchor = CGPoint(x: layer.anchorPoint.x * bounds.width, y: layer.anchorPoint.y * bounds.height)
        layer.transform = CATransform3DScale(
            CATransform3DMakeTranslation(
                place.minX - anchor.x + anchor.x * scale.width, place.minY - anchor.y + anchor.y * scale.height, 0),
            scale.width, scale.height, 1)
    }
}

private struct AppRowGlass: View {
    var size: CGSize
    var radius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Color.clear
            .frame(width: size.width, height: size.height)
            .panelGlass(in: shape)
            .overlay(GlassRim(shape: shape))
            // Below the name, which is above the middle.
            .offset(y: (AppRowName.height + AppRowName.gap) / 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The name of an app in a small drop of glass.
private struct AppRowName: View {
    /// The gap is between it and the row.
    static let height: CGFloat = 28, gap: CGFloat = 7
    var text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 13)
            .frame(height: Self.height)
            .panelGlass(in: Capsule())
            .overlay(GlassRim(shape: Capsule()))
            .frame(maxWidth: 280)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
