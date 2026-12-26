import AppKit
import MagicPadCore
import SwiftUI

/// The popup while a finger is on Switch Apps: a row with their icons at the bottom of the screen, and below it the
/// name of the chosen one. It is there as soon as the finger touches, and stays as it is. If the chosen app has
/// several windows, its icon rises, and a panel with them flows out of the row above it.
///
/// The row is drawn when the finger comes down. From then on, only layers and one small piece of glass move. Having
/// SwiftUI go over the whole popup for every app took far longer than switching to it.
@MainActor
final class AppRow: NSObject {
    private let panel: NSPanel
    private let content = AppRowContent()
    /// What the row was drawn for, starting with the app where the user was.
    private var ids: [pid_t] = []
    private var isShown = false
    /// When the finger lifted, or nil while it is there.
    private var restingSince: Double?
    /// Whether a finger has moved since the row came up, and whether the row is on its way out.
    private var hasMoved = false, isClosing = false

    override init() {
        panel = GlassPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        super.init()
        panel.contentView = content
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.alphaValue = 0
        panel.liesOverEverything()
        AppSwitcher.shared.onPicture = { [weak self] in self?.content.show($1, of: $0) }
        AppSwitcher.shared.onWindowCount = { [weak self] in self?.countWindows() }
    }

    /// Draws the popup once without showing it, because the first time takes longest.
    func warmUp() {
        draw([])
        panel.showInEverySpace()
        perform(#selector(close), with: nil, afterDelay: 0.5)
    }

    /// Call this when a finger comes down, and with every movement. `part` is where it is among the windows, if it is there.
    func show(_ entries: [AppSwitcher.Entry], _ reach: Reach, _ list: AppSwitcher.Windows?, _ part: Reach?) {
        guard entries.indices.contains(reach.choice.index) else { return }
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        restingSince = nil
        if isClosing || !isShown { (hasMoved, isClosing) = (false, false) }
        if !reach.isAtRest || part != nil { hasMoved = true }
        // Another slide can start while the popup is still there. In a new row, the glass starts where it belongs.
        let isNew = !entries.elementsEqual(ids) { $0.app.id == $1 }
        if isNew { draw(entries) }
        let app = entries[reach.choice.index].app
        let windows = list.map { AppRowContent.Windows(app: app.id, all: $0.all, icon: AppSwitcher.shared.icon(of: app)) }
        content.show(reach, windows, part, isNew: isNew || !isShown)
        if !panel.isVisible { panel.showInEverySpace() }
        guard !isShown else { return }
        isShown = true
        fade(to: 1, for: hasMoved ? 0 : 0.1)
    }

    /// The finger lifted, but the row stays until `hide()`.
    func letGo() {
        guard restingSince == nil else { return }
        restingSince = CACurrentMediaTime()
        content.letGo()
    }

    /// Fades out, once it has been there for a moment after the finger lifted. If the finger only rested, there is no choice to
    /// show any more, so that doesn't take a moment.
    func hide() {
        letGo()
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        guard isShown, let restingSince else { return close() }
        isClosing = true
        guard hasMoved else { return fadeOut() }
        perform(#selector(fadeOut), with: nil, afterDelay: max(0, restingSince + 0.45 - CACurrentMediaTime()))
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
        let frame = NSRect(x: visible.minX, y: visible.minY, width: visible.width, height: AppRowContent.height)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        ids = entries.map(\.app.id)
        content.draw(entries.map { AppSwitcher.shared.icon(of: $0.app) }, names: entries.map(\.app.name))
        countWindows()
    }

    /// Apps can answer when the row is already there.
    private func countWindows() { content.show(windowCounts: ids.map(AppSwitcher.shared.windowCount)) }
}

/// The popup's glass with the icons on it. A drop of glass is on the chosen icon, see `StickyDrop`. It leans a little
/// toward the finger and flows over to the next one. When the finger goes up to the windows, it flows up through the
/// bridge to the chosen one. The icon that it lets go of is pulled along a little. All icons are always in front of it: one that
/// went below it when another is chosen would blur from one moment to the next.
///
/// `WindowsDemo` shows a small one in the settings.
@MainActor
final class AppRowContent: NSView {
    struct Windows {
        let app: pid_t
        let all: [AppWindows.Window]
        let icon: CGImage?
    }

    /// With room around the glass for its shadow.
    static let height: CGFloat = 296
    private static let icon: CGFloat = 58, gap: CGFloat = 8, margin: CGFloat = 6
    /// From an icon to the middle of the dots below it. Less than 0, because icons have an empty edge.
    private static let dotsBelow: CGFloat = -0.5
    /// Where the row starts, above the name.
    private static let bottom: CGFloat = 14 + AppRowName.height + AppRowName.gap
    /// From the row to the windows. The icon rises by almost as much.
    private static let distance: CGFloat = 14, rise: CGFloat = 12
    private static let window = CGSize(width: 146, height: 104), windowRadius: CGFloat = 16, narrowestWindow: CGFloat = 84

    private let glass = LiquidBody(.ground), dropGlass = LiquidBody(.drop)
    private let front = NSView()
    /// Moves along with the glass. The names in it stay where they are.
    private let nameplate = NSView()
    /// One for each app, drawn when the finger comes down: a new size of Apple's glass takes milliseconds.
    private var names: [String: NSHostingView<AppRowName>] = [:]
    private var texts: [String] = []
    private var icons: [CALayer] = []
    /// Below the icons, and moving along with them.
    private var dots: [WindowDots] = []
    private var cell: CGFloat = 0

    /// Where the finger is. Nil when it has lifted.
    private var finger: Reach?
    private var choice = Choice(index: 0, count: 1)
    private var motion = RowMotion()
    private var drop = StickyDrop(size: 74)
    /// Whether the drop was at the windows last time.
    private var wasUp = false
    /// The name follows the drop, but not up to the windows.
    private var name = Spring()
    private var namePlace = 0.0
    /// How far each icon has risen.
    private var risen: [Follower] = []

    /// The windows that are there, or were until the panel closed.
    private var windows: Windows?
    private var cards: [WindowCard] = []
    private var windowWidth = AppRowContent.window.width
    /// How far the panel is open, and where its edges and the icon it comes from are.
    private var open = Follower(stiffness: 420, damping: 32), cardsShown = Follower(stiffness: 420, damping: 41)
    private var left = Follower(stiffness: 520, damping: 40), right = Follower(stiffness: 520, damping: 40)
    private var neck = Follower(stiffness: 700, damping: 48)
    /// Where the finger is among them, or was last.
    private var part: Reach?
    private var isUp = false
    private var windowMotion = RowMotion()
    /// 0 while the drop belongs to the icons, and 1 at the windows. It swings a little, and with it the glass below: the panel
    /// swells when the drop gets there, and the row gets thinner.
    private var level = Follower(stiffness: 300, damping: 17)

    /// Only runs while something moves.
    private lazy var ticker = Ticker(for: self) { [weak self] in self?.step(by: $0) ?? false }

    init() {
        super.init(frame: .zero)
        for view in [glass, dropGlass, front, nameplate] as [NSView] {
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        front.wantsLayer = true
        nameplate.wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        withoutAnimation { updateColors() }
    }

    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    private func updateColors() {
        dropGlass.isDark = isDark
        glass.isDark = isDark
        for dots in dots { dots.isDark = isDark }
    }

    // MARK: A new row

    func draw(_ images: [CGImage?], names texts: [String]) {
        stop()
        // With many apps, they get smaller.
        let full = Self.icon + 2 * Self.gap
        cell = min(full, (bounds.width * 0.9 - 2 * Self.margin) / CGFloat(max(images.count, 1)))
        choice = Choice(index: 0, count: max(images.count, 1))
        withoutAnimation {
            while icons.count > images.count {
                icons.removeLast().removeFromSuperlayer()
                dots.removeLast()
            }
            while icons.count < images.count {
                let icon = CALayer()
                icon.contentsGravity = .resizeAspect
                icon.minificationFilter = .trilinear
                icons.append(icon)
                front.layer?.addSublayer(icon)
                let dots = WindowDots()
                dots.opacity = 0
                icon.addSublayer(dots)
                self.dots.append(dots)
            }
            let side = cell * Self.icon / full
            for (icon, image) in zip(icons, images) {
                icon.contents = image
                icon.bounds.size = CGSize(width: side, height: side)
                icon.opacity = 1
            }
            for dots in dots { dots.position = CGPoint(x: side / 2, y: -Self.dotsBelow * side / Self.icon) }
            updateColors()
            draw(texts)
        }
        reset()
        step(by: 0)
    }

    /// How many windows each app has.
    func show(windowCounts: [Int]) {
        withoutAnimation {
            for (dots, count) in zip(dots, windowCounts) { dots.show(count, scale: cell / (Self.icon + 2 * Self.gap)) }
        }
    }

    /// Everything goes straight to its place, without windows.
    private func reset() {
        motion.reset(count: icons.count, chosen: choice.index)
        risen = icons.map { _ in Follower(stiffness: 520, damping: 32) }
        withoutAnimation { cards.forEach { $0.removeFromSuperlayer() } }
        cards = []
        windows = nil
        isUp = false
        part = nil
        open.snap(to: 0)
        level.snap(to: 0)
        drop = StickyDrop(size: cell)
        wasUp = false
        name = Spring()
        namePlace = Double(choice.index)
        dim()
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

    // MARK: Following the finger

    func show(_ reach: Reach, _ new: Windows?, _ part: Reach?, isNew: Bool) {
        let isSwitched = isNew || reach.choice.index != choice.index
        let isOther = isSwitched || new?.app != (open.goal > 0 ? windows?.app : nil) || new.map { $0.all != windows?.all } ?? false
        // The finger rests.
        guard isOther || reach != finger || part != self.part || (part != nil) != isUp || reach.past != 0 || part?.past ?? 0 != 0
        else { return }
        finger = reach
        choice = reach.choice
        if isSwitched { withoutAnimation { showName() } }
        if isNew { reset() }
        motion.push(by: reach.past)
        if isOther { show(new) }
        go(to: part)
        // The first picture doesn't wait for the screen.
        if isSwitched { step(by: 0) }
        ticker.start()
    }

    /// The glass settles on what is chosen.
    func letGo() {
        guard finger != nil else { return }
        finger = nil
        ticker.start()
    }

    /// Doesn't keep the pictures of the windows either.
    func stop() {
        ticker.stop()
        withoutAnimation { cards.forEach { $0.removeFromSuperlayer() } }
        cards = []
        windows = nil
    }

    /// Opens the panel, closes it, or lets it flow over to another app.
    private func show(_ new: Windows?) {
        for index in risen.indices { risen[index].goal = new != nil && index == choice.index ? 1 : 0 }
        open.goal = new == nil ? 0 : 1
        guard let new else { return }
        let isClosed = open.value < 0.05
        if isClosed || new.app != windows?.app || new.all != windows?.all { drawCards(of: new) }
        windows = new
        // With many windows, they get narrower. The panel is above the app, as far as the screen allows.
        let icon = x(Double(choice.index) + 0.5), half = CGFloat(new.all.count) * windowWidth / 2 + Self.margin
        let middle = min(max(icon, half + 20), max(bounds.width - half - 20, bounds.midX)).rounded()
        neck.goal = icon
        left.goal = middle - half
        right.goal = middle + half
        if isClosed {
            neck.snap(to: icon)
            left.snap(to: left.goal)
            right.snap(to: right.goal)
        }
    }

    /// A new picture of a window. `once` is for one that stays the same.
    func show(_ picture: CGImage, of window: UInt32, once: Bool = false) {
        guard let card = cards.first(where: { $0.window == window }), !once || card.picture.contents == nil else { return }
        withoutAnimation { card.show(picture) }
    }

    private func drawCards(of new: Windows) {
        let room = bounds.width - 40 - 2 * Self.margin
        windowWidth = max(min(Self.window.width, (room / CGFloat(new.all.count)).rounded(.down)), Self.narrowestWindow)
        let size = CGSize(width: windowWidth, height: Self.window.height), scale = window?.backingScaleFactor ?? 2
        // Those of the app before fade out where they are.
        for card in cards {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.12)
            CATransaction.setCompletionBlock { card.removeFromSuperlayer() }
            card.opacity = 0
            CATransaction.commit()
        }
        withoutAnimation {
            cards = new.all.map { WindowCard($0, icon: new.icon, in: size, isDark: isDark, scale: scale) }
            for card in cards {
                AppSwitcher.shared.picture(of: card.window).map(card.show)
                card.opacity = 0
                front.layer?.addSublayer(card)
            }
        }
        windowMotion.reset(count: cards.count, chosen: -1)
        cardsShown.snap(to: 0)
        cardsShown.goal = 1
    }

    /// Up to the windows or down again.
    private func go(to new: Reach?) {
        let isNow = new.map { cards.indices.contains($0.choice.index) } ?? false
        if isNow { part = new }
        if let past = new?.past { windowMotion.push(by: past) }
        guard isNow != isUp else { return }
        isUp = isNow
        if isUp { windowMotion.reset(count: cards.count, chosen: -1) }
        level.goal = isUp ? 1 : 0
        dim()
    }

    /// While the finger is up at the windows of an app, the others step back.
    private func dim() {
        for (index, icon) in icons.enumerated() { icon.opacity = isUp && index != choice.index ? 0.4 : 1 }
    }

    // MARK: Moving

    /// Where the drop belongs, and where the finger pulls it.
    private var hold: StickyDrop.Hold {
        let icon = StickyDrop.Point(x: x(Double(choice.index) + 0.5), y: middle + (risen.indices.contains(choice.index) ? risen[choice.index].value * Self.rise : 0))
        guard isUp, let part else {
            let pull = StickyDrop.Point(
                x: (finger.map { Self.pull($0, by: motion.push) } ?? 0) * cell,
                // The windows already pull at it while the finger is still on its way up.
                y: open.goal > 0 ? Self.sticky(finger?.climb ?? 0) * cell * 0.3 : 0)
            return .init(thing: choice.index, place: icon, pull: pull, isPulled: finger != nil)
        }
        let window = StickyDrop.Point(x: windowX(Double(part.choice.index) + 0.5), y: windowMiddle)
        let down = Self.sticky(finger == nil ? 0 : part.climb)
        let pull = StickyDrop.Point(
            x: (finger == nil ? 0 : Self.pull(part, by: windowMotion.push)) * windowWidth * (1 - down) + (icon.x - window.x) * 0.2 * down,
            y: -down * Self.window.height * 0.27)
        return .init(thing: 1000 + part.choice.index, place: window, pull: pull, isPulled: finger != nil)
    }

    /// How far the finger pulls the drop to the side, as a part of the room for one of them. At first, it hardly gives.
    private static func pull(_ reach: Reach, by push: Double) -> Double {
        let lean = min(max(reach.position - Double(reach.choice.index) - 0.5, -0.6), 0.6)
        return (lean < 0 ? -1 : 1) * pow(abs(lean), 1.3) * 0.5 + push * 0.1
    }

    private static func sticky(_ share: Double) -> Double { pow(min(max(share, 0), 1), 1.4) }

    /// How far up between the row and the windows something is, from 0 to 1.
    private func climb(_ height: Double) -> Double {
        let share = (height - middle - Self.rise) / max(windowMiddle - middle - Self.rise, 1)
        let inside = min(max(share, 0), 1)
        return inside * inside * (3 - 2 * inside)
    }

    /// The drop's size there: like an icon in the row, and like a window up there.
    private func box(at point: StickyDrop.Point) -> LiquidBox {
        let share = climb(point.y)
        return LiquidBox(
            x: point.x, y: point.y, width: mix(cell, windowWidth, share), height: mix(cell, Self.window.height, share),
            radius: mix(Self.radius(cell: cell), Self.windowRadius, share))
    }

    /// The glass below only gives where the drop is less than this from its edge.
    private static let inset = -8.0
    private static func radius(cell: CGFloat) -> CGFloat { cell * 0.29 }

    /// Returns whether anything still has to move.
    @discardableResult
    private func step(by time: Double) -> Bool {
        guard icons.indices.contains(choice.index) else { return false }
        for index in risen.indices { risen[index].step(by: time) }
        open.step(by: time)
        cardsShown.step(by: time)
        left.step(by: time)
        right.step(by: time)
        neck.step(by: time)
        level.step(by: time)
        motion.step(by: time, chosen: choice.index)
        windowMotion.step(by: time, chosen: isUp ? part?.choice.index ?? -1 : -1)
        let hold = hold
        drop.step(by: time, hold, isLevel: (hold.thing >= 1000) == wasUp)
        wasUp = hold.thing >= 1000
        let place = Double(choice.index)
        if place != namePlace {
            name.jump(by: (namePlace - place) * cell, stiffness: 900, damping: 45)
            namePlace = place
        }
        name.step(by: time)
        withoutAnimation {
            moveGlass()
            moveIcons()
            moveCards()
        }
        return motion.isMoving || drop.isMoving || !name.isAtRest || open.isMoving || level.isMoving || risen.contains(where: \.isMoving)
            || open.goal > 0 && (left.isMoving || right.isMoving || neck.isMoving || cardsShown.isMoving)
            || windowMotion.isMoving
    }

    private func moveGlass() {
        let level = level.value, height = cell + 2 * Self.margin - 3 * level
        var boxes = [LiquidBox(
            x: bounds.midX, y: middle, width: CGFloat(icons.count) * cell + 2 * Self.margin, height: height,
            radius: Self.radius(cell: cell) + Self.margin)]
        // First it comes up out of the icon, and then it gets wide.
        let open = max(open.value, 0), wide = max((open - 0.18) / 0.82, 0), icon = cell * 0.8
        let shape = drop.shape(box)
        if open > 0.01 {
            let y = mix(middle, windowMiddle, min(open * 1.12, 1.03))
            let left = mix(neck.value - icon / 2, left.value, wide), right = mix(neck.value + icon / 2, right.value, wide)
            boxes.append(LiquidBox(
                x: (left + right) / 2, y: y, width: right - left,
                height: mix(icon, Self.window.height + 2 * Self.margin, open) + 4 * level, radius: Self.windowRadius + Self.margin))
            boxes.append(LiquidBox(
                x: neck.value, y: (middle + y) / 2, width: mix(icon * 0.8, icon * 0.94, min(open, 1)), height: y - middle, radius: 8))
            // It swells wherever the drop goes through between the two, and closes behind it.
            func swell(_ height: Double) -> Double {
                let share = climb(height)
                return mix(Self.inset, 5, min(6 * share * (1 - share), 1))
            }
            let more = swell(shape.y)
            if more > Self.inset + 0.1 { boxes.append(shape.grown(by: more)) }
        }
        // It also bulges where the drop swings past the end of the row or of the panel.
        for ground in boxes.prefix(2) {
            if abs(shape.y - ground.y) < ground.halfHeight, abs(shape.x - ground.x) + shape.halfWidth > ground.halfWidth - 5 {
                boxes.append(shape.grown(by: Self.inset))
            }
        }
        glass.flow(around: boxes)
        dropGlass.flow(around: [shape])
    }

    /// The glass tugs at what it is leaving, which then swings back. `reach` is about how big that is.
    private func tug(at place: CGPoint, reach: CGFloat) -> CGSize {
        let tail = drop.tail, body = drop.body
        let (x, y) = ((tail.x - place.x) / reach, (tail.y - place.y) / reach), share = exp(-(x * x + y * y) * 4)
        func most(_ way: Double) -> Double { min(max(way * 0.17, -10), 10) * share }
        return CGSize(width: most(body.x - tail.x), height: most(body.y - tail.y))
    }

    private func moveIcons() {
        let pull = isUp ? .init(x: 0, y: 0) : hold.pull
        // On whole points, so that the text stays sharp.
        nameplate.layer?.transform = CATransform3DMakeTranslation(
            (x(namePlace + 0.5) + name.distance + pull.x * 0.2 - bounds.midX).rounded(),
            (Self.bottom - AppRowName.gap - AppRowName.height / 2 - bounds.midY).rounded(), 0)
        for (index, icon) in icons.enumerated() {
            let swelling = motion.swelling[index].value
            let place = CGPoint(
                x: x(Double(index) + 0.5), y: middle + risen[index].value * Self.rise)
            // The chosen one leans a little toward the finger.
            let tug = tug(at: place, reach: cell), lean = index == choice.index ? 0.14 : 0
            icon.position = CGPoint(x: place.x + tug.width + pull.x * lean, y: place.y + tug.height + pull.y * lean)
            let scale = 1 + 0.07 * swelling
            icon.transform = CATransform3DMakeScale(scale, scale, 1)
        }
    }

    private func moveCards() {
        // They come out of the icon with the panel.
        let shown = min(open.value, max(cardsShown.value, 0)), far = min(max((open.value - 0.18) / 0.82, 0), 1.05)
        let opacity = Float(min(max((shown - 0.2) / 0.5, 0), 1)), pull = isUp ? hold.pull : .init(x: 0, y: 0)
        for (index, card) in cards.enumerated() {
            let swelling = windowMotion.swelling.indices.contains(index) ? windowMotion.swelling[index].value : 0
            let place = CGPoint(x: mix(neck.value, windowX(Double(index) + 0.5), far), y: mix(middle, windowMiddle, min(open.value * 1.12, 1)))
            let tug = tug(at: place, reach: windowWidth), lean = isUp && index == part?.choice.index ? 0.08 : 0
            // On whole points, so that the title stays sharp.
            card.position = CGPoint(
                x: (place.x + tug.width * 0.8 + pull.x * lean).rounded(), y: (place.y + tug.height * 0.8 + pull.y * lean).rounded())
            let scale = mix(0.5, 1, min(open.value, 1))
            card.transform = CATransform3DMakeScale(scale, scale, 1)
            card.picture.transform = CATransform3DMakeScale(1 + 0.07 * swelling, 1 + 0.07 * swelling, 1)
            card.opacity = opacity
        }
    }

    private func mix(_ a: CGFloat, _ b: CGFloat, _ share: CGFloat) -> CGFloat { a + (b - a) * share }

    /// The middle of the row and of the windows, from below.
    private var middle: CGFloat { Self.bottom + Self.margin + cell / 2 }
    private var windowMiddle: CGFloat {
        Self.bottom + cell + 3 * Self.margin + Self.distance + Self.window.height / 2
    }

    /// Where a place in the row is. 0 is the left edge of the first icon's cell.
    private func x(_ place: Double) -> CGFloat { bounds.midX + (CGFloat(place) - CGFloat(icons.count) / 2) * cell }
    /// The same for the windows.
    private func windowX(_ place: Double) -> CGFloat {
        (left.value + right.value) / 2 + (CGFloat(place) - CGFloat(cards.count) / 2) * windowWidth
    }
}

/// The name of an app in a small drop of glass.
private struct AppRowName: View {
    /// The gap is between it and the row above.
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
