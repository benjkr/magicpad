import AppKit
import MagicPadCore

/// The chosen window of Switch Apps, large in the middle of the screen, with the ones before and after it smaller at its sides. Nothing is brought
/// to the front until the key is let go: that takes time, above all to another space, and lagged behind a quick finger.
///
/// The user chose this carousel out of three designs, and wants it smooth and snappy, without motion sickness. So:
/// - The window in the middle doesn't move along with the finger. With each step, all go exactly one place on, without going past it.
/// - When the finger is quick, nothing flies by. Only the one in the middle changes, in place, and those at the sides are gone until it slows down.
/// - It comes and goes by fading, and not by growing.
@MainActor
final class WindowPreview {
    private let panel: NSPanel
    private let content = WindowPreviewContent()
    private var isShown = false

    init() {
        panel = GlassPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.contentView = content
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.liesOverEverything()
        content.onGone = { [weak self] in
            guard let self, !isShown else { return }
            panel.orderOut(nil)
        }
        AppSwitcher.shared.onPreview = { [weak self] in self?.content.show($1, of: $0) }
    }

    /// What is on the screen, for `PerformanceRecorder`.
    var scene: String? { panel.isVisible ? "Window preview" : nil }

    /// Call this with every movement of the finger. `part` is where it is among the windows, if it is there.
    func show(_ entries: [AppSwitcher.Entry], _ reach: Reach, _ list: AppSwitcher.Windows?, _ part: Reach?) {
        // A finger that only touches hasn't chosen anything.
        guard AppSwitcher.shared.hasPreviews, isShown || !reach.isAtRest || part != nil, entries.indices.contains(reach.choice.index) else { return }
        if !isShown {
            let mouse = NSEvent.mouseLocation
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
            isShown = true
            content.reset()
            if panel.frame != screen.frame { panel.setFrame(screen.frame, display: false) }
            panel.showInEverySpace()
        }
        content.follow(part?.position ?? reach.position)
        content.show(entries, reach.choice.index, list, part?.choice.index)
    }

    /// The key was let go.
    func hide() {
        guard isShown else { return }
        isShown = false
        content.leave()
    }
}

@MainActor
private final class WindowPreviewContent: NSView {
    /// One place in the row: an app with its front window, or one of its windows.
    private struct Item: Equatable {
        let app: AppSwitcher.App
        let window: AppWindows.Window?
        static func == (one: Self, other: Self) -> Bool { one.app.id == other.app.id && one.window?.id == other.window?.id }
    }

    /// How large the one in the middle is at most, as a part of the screen.
    private static let room = CGSize(width: 0.46, height: 0.54)
    /// Those at the sides: their size, and how far they are from the middle, as a part of the width of the screen.
    private static let side = 0.6, distance = 0.285
    /// How much darker they are.
    private static let shade = 0.5
    /// Steps that follow each other faster than this don't slide, and after such a pause those at the sides are back.
    private static let haste = 0.17
    /// The same for the first step, when nobody knows yet how fast the next one follows: so many steps a second.
    private static let hastySpeed = 11.0
    /// How far a new one comes from the side when the finger is quick, in points. Just enough to see which way it goes.
    private static let hint = 14.0
    private static let radius: CGFloat = 12

    /// Called when nothing can be seen any more.
    var onGone: (() -> Void)?

    private var cards: [PreviewCard] = []
    private var items: [Item] = [], chosen = 0
    /// Whether the row goes round, as that of the apps does, and not that of the windows.
    private var isRound = true
    private var lastStep = 0.0
    /// Where the finger was, and how fast it goes, in steps a second.
    private var finger: (place: Double, time: Double)?, speed = 0.0
    private var isHasty = false, isLeaving = false
    private let dim = CALayer(), plate = PreviewPlate()
    private var dimming = Follower(stiffness: 900, damping: 60)
    private lazy var ticker = Ticker(for: self) { [weak self] in self?.step(by: $0) ?? false }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        appearance = NSAppearance(named: .darkAqua)
        dim.backgroundColor = .black
        dim.opacity = 0
        plate.zPosition = 1000
        layer?.addSublayer(dim)
        layer?.addSublayer(plate)
    }

    required init?(coder: NSCoder) { nil }

    func reset() {
        withoutAnimation { cards.forEach { $0.removeFromSuperlayer() } }
        cards = []
        items = []
        lastStep = 0
        (finger, speed) = (nil, 0)
        isHasty = false
        isLeaving = false
    }

    /// Call this with every movement, before `show`.
    func follow(_ place: Double) {
        let now = CACurrentMediaTime()
        defer { finger = (place, now) }
        guard let finger, now > finger.time else { return }
        let time = now - finger.time, new = abs(place - finger.place) / time
        // A jump is the way around the row, or from the apps to windows.
        guard abs(place - finger.place) < 2 else { return }
        speed += (new - speed) * (1 - exp(-time / 0.02))
    }

    // MARK: What is shown

    func show(_ entries: [AppSwitcher.Entry], _ index: Int, _ list: AppSwitcher.Windows?, _ part: Int?) {
        let app = entries[index].app
        let new: [Item], place: Int
        if let part, let list, list.all.indices.contains(part) {
            (new, place, isRound) = (list.all.map { Item(app: app, window: $0) }, part, false)
        } else {
            (new, place, isRound) = (entries.map { Item(app: $0.app, window: AppSwitcher.shared.frontWindow(of: $0.app.id)) }, index, true)
        }
        guard new != items || place != chosen else { return }
        let old = items.indices.contains(chosen) ? items[chosen] : nil, isSameRow = new == items
        let way = isSameRow ? distance(from: chosen, to: place) : 0
        (items, chosen) = (new, place)
        // The same window, seen from the apps or from the windows of its app: only those at its sides are others.
        let isStep = old != new[place], now = CACurrentMediaTime()
        if isStep {
            isHasty = old != nil && (now - lastStep < Self.haste || abs(way) > 1 || speed > Self.hastySpeed)
            lastStep = now
        }
        withoutAnimation {
            dim.frame = bounds
            arrange(way: way.signum(), slides: isStep && abs(way) == 1 && !isHasty && !Self.reducesMotion)
            plate.show(new[place].window.map(\.title) ?? app.name, of: app, scale: window?.backingScaleFactor ?? 2)
            plate.position = CGPoint(x: middle.x, y: (middle.y - bounds.height * Self.room.height / 2 - 36).rounded())
        }
        dimming.goal = 0.34
        plate.shown.goal = 1
        ticker.start()
    }

    /// A picture that took longer than the finger.
    func show(_ image: CGImage, of window: UInt32) {
        withoutAnimation { cards.forEach { if $0.item == window { $0.show(image, isNew: true) } } }
    }

    private static var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var middle: CGPoint { CGPoint(x: bounds.midX, y: (bounds.midY + 6).rounded()) }

    /// The shorter way around, if the row goes round.
    private func distance(from one: Int, to other: Int) -> Int {
        let way = other - one, count = items.count
        guard isRound, count > 2 else { return way }
        return way > count / 2 ? way - count : way < -(count / 2) ? way + count : way
    }

    /// Puts each one in its place. With `slides`, those that are there already go to their new places. Otherwise new ones fade in over them.
    private func arrange(way: Int, slides: Bool) {
        var places = [0]
        if !isHasty { places += [-1, 1] }
        var wanted: [(item: Item, place: Int)] = []
        for place in places {
            var index = chosen + place
            if isRound, items.count > 2 { index = (index + items.count) % items.count }
            if items.indices.contains(index) { wanted.append((items[index], place)) }
        }
        var left = cards.filter { !$0.isLeaving }
        for (item, place) in wanted {
            let key = PreviewCard.Key(app: item.app.id, window: item.window?.id ?? 0)
            if let index = left.firstIndex(where: { $0.key == key && (slides || $0.place == place) }) {
                let card = left.remove(at: index)
                card.place = place
                card.go(to: goal(place))
                continue
            }
            let image = item.window.flatMap { AppSwitcher.shared.preview(of: $0.id) }
            let size = size(of: image.map { CGSize(width: $0.width, height: $0.height) } ?? item.window?.size)
            let card = PreviewCard(key: key, size: size, radius: Self.radius, icon: AppSwitcher.shared.icon(of: item.app))
            if let image { card.show(image, isNew: false) }
            card.place = place
            // One that interrupts a slide takes over at once, or both could be seen next to each other.
            if place == 0, !slides, left.contains(where: \.isSliding) { card.appear() }
            card.start(at: goal(place), from: slides ? Double(way) * bounds.width * 0.05 : place == 0 && !Self.reducesMotion ? Double(way) * Self.hint : 0)
            layer?.addSublayer(card)
            cards.append(card)
        }
        for card in left {
            // The next one fades in over it, and only then it goes. Otherwise what is behind would shine through for a moment.
            let isCovered = card.place == 0 && !slides && !card.isSliding
            card.leave(after: isCovered ? 0.035 : 0, to: slides ? goal(card.place - way).x : nil)
        }
    }

    private func goal(_ place: Int) -> PreviewCard.Goal {
        place == 0 ? .init(x: 0, scale: 1, shade: 0)
            : .init(x: Double(place) * bounds.width * Self.distance * (abs(place) > 1 ? 0.62 : 1), scale: Self.side, shade: Self.shade)
    }

    /// As large as it fits.
    private func size(of window: CGSize?) -> CGSize {
        let room = CGSize(width: bounds.width * Self.room.width, height: bounds.height * Self.room.height)
        guard let size = window, size.width > 1, size.height > 1 else { return CGSize(width: room.height * 1.4, height: room.height) }
        let scale = min(room.width / size.width, room.height / size.height)
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }

    func leave() {
        isLeaving = true
        cards.forEach { $0.leave(after: 0, to: nil) }
        dimming.goal = 0
        plate.shown.goal = 0
        ticker.start()
    }

    // MARK: Moving

    private func step(by seconds: Double) -> Bool {
        var isMoving = false
        withoutAnimation {
            // The finger has slowed down.
            if isHasty, !isLeaving {
                isMoving = true
                if CACurrentMediaTime() - lastStep > Self.haste {
                    isHasty = false
                    arrange(way: 0, slides: false)
                }
            }
            dimming.step(by: seconds)
            dim.opacity = Float(dimming.value)
            if plate.step(by: seconds) { isMoving = true }
            for card in cards where card.step(by: seconds, around: middle) { isMoving = true }
            cards.removeAll {
                guard $0.isGone else { return false }
                $0.removeFromSuperlayer()
                return true
            }
        }
        if isMoving || dimming.isMoving { return true }
        if isLeaving { onGone?() }
        return false
    }
}

/// One window in the preview.
@MainActor
private final class PreviewCard: CALayer {
    struct Key: Equatable { let app: pid_t, window: UInt32 }
    /// Its place from the middle, and how dark it is.
    struct Goal { let x, scale, shade: Double }

    let key: Key
    var item: UInt32 { key.window }
    /// 0 is in the middle, -1 to its left.
    var place = 0
    private(set) var isLeaving = false
    private let picture = CALayer(), cover = CALayer(), symbol = CALayer()
    // All of them stop without going past their goal.
    private var x = Follower(stiffness: 800, damping: 57), size = Follower(stiffness: 800, damping: 57), dark = Follower(stiffness: 800, damping: 57)
    private var shown = Follower(stiffness: 5200, damping: 144)
    private var delay = 0.0

    init(key: Key, size: CGSize, radius: CGFloat, icon: CGImage?) {
        self.key = key
        super.init()
        bounds.size = size
        shadowOpacity = 0.5
        shadowRadius = 26
        shadowOffset = CGSize(width: 0, height: -12)
        shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        for layer in [picture, cover] {
            layer.frame = bounds
            layer.cornerRadius = radius
            layer.cornerCurve = .continuous
        }
        picture.masksToBounds = true
        picture.backgroundColor = CGColor(srgbRed: 0.12, green: 0.12, blue: 0.13, alpha: 1)
        picture.borderWidth = 1
        picture.borderColor = CGColor(gray: 1, alpha: 0.22)
        // Until there is a picture.
        let side: CGFloat = 96
        symbol.frame = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
        symbol.contents = icon
        symbol.contentsGravity = .resizeAspect
        symbol.minificationFilter = .trilinear
        cover.backgroundColor = .black
        cover.opacity = 0
        addSublayer(picture)
        addSublayer(symbol)
        addSublayer(cover)
        opacity = 0
    }

    /// Core Animation copies it for what is on the screen.
    nonisolated override init(layer: Any) {
        key = MainActor.assumeIsolated { (layer as? PreviewCard)?.key } ?? Key(app: 0, window: 0)
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ image: CGImage, isNew: Bool) {
        if isNew, symbol.opacity > 0 {
            let fade = CATransition()
            fade.duration = 0.1
            picture.add(fade, forKey: "fade")
        }
        symbol.opacity = 0
        picture.contents = image
        picture.contentsGravity = .resizeAspectFill
        picture.minificationFilter = .trilinear
    }

    var isSliding: Bool { abs(x.value - x.goal) > 20 }

    /// Skips most of fading in.
    func appear() { shown.snap(to: 0.7) }

    func start(at goal: Goal, from offset: Double) {
        x.snap(to: goal.x + offset)
        size.snap(to: goal.scale)
        dark.snap(to: goal.shade)
        shown.goal = 1
        go(to: goal)
    }

    func go(to goal: Goal) {
        (x.goal, size.goal, dark.goal) = (goal.x, goal.scale, goal.shade)
        zPosition = place == 0 ? 500 : 400
    }

    /// Fades out after so many seconds, on its way to `place` if there is one.
    func leave(after seconds: Double, to place: Double?) {
        isLeaving = true
        delay = seconds
        if let place { x.goal = place }
        zPosition -= 150
    }

    var isGone: Bool { isLeaving && delay <= 0 && shown.goal == 0 && !shown.isMoving }

    /// Returns whether it still moves.
    func step(by seconds: Double, around middle: CGPoint) -> Bool {
        if isLeaving {
            delay -= seconds
            if delay <= 0 { shown.goal = 0 }
        }
        x.step(by: seconds)
        size.step(by: seconds)
        dark.step(by: seconds)
        shown.step(by: seconds)
        position = CGPoint(x: middle.x + x.value, y: middle.y)
        transform = CATransform3DMakeScale(size.value, size.value, 1)
        cover.opacity = Float(dark.value)
        opacity = Float(min(max(shown.value, 0), 1))
        return x.isMoving || size.isMoving || dark.isMoving || shown.isMoving || isLeaving && !isGone
    }
}

/// The name of the chosen window and its app. It stays where it is, whatever size the window has.
@MainActor
private final class PreviewPlate: CALayer {
    private let icon = CALayer(), text = CATextLayer()
    var shown = Follower(stiffness: 2600, damping: 102)

    override init() {
        super.init()
        backgroundColor = CGColor(srgbRed: 0.09, green: 0.09, blue: 0.098, alpha: 0.96)
        borderColor = CGColor(gray: 1, alpha: 0.14)
        borderWidth = 1
        cornerRadius = 18
        cornerCurve = .continuous
        opacity = 0
        icon.frame = CGRect(x: 8, y: 6, width: 24, height: 24)
        icon.minificationFilter = .trilinear
        text.truncationMode = .end
        addSublayer(icon)
        addSublayer(text)
    }

    nonisolated override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }

    func show(_ title: String, of app: AppSwitcher.App, scale: CGFloat) {
        let words = NSMutableAttributedString(
            string: title, attributes: [.font: NSFont.systemFont(ofSize: 13.5, weight: .semibold), .foregroundColor: NSColor.white])
        if title != app.name {
            words.append(NSAttributedString(string: "  " + app.name, attributes: [
                .font: NSFont.systemFont(ofSize: 13.5), .foregroundColor: NSColor.white.withAlphaComponent(0.55),
            ]))
        }
        let width = min(ceil(words.size().width), 440)
        icon.contents = AppSwitcher.shared.icon(of: app)
        text.contentsScale = scale
        text.string = words
        text.frame = CGRect(x: 39, y: 9, width: width + 2, height: 18)
        bounds.size = CGSize(width: width + 55, height: 36)
    }

    func step(by seconds: Double) -> Bool {
        shown.step(by: seconds)
        opacity = Float(min(max(shown.value, 0), 1))
        return shown.isMoving
    }
}
