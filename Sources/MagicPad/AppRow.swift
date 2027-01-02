import AppKit
import MagicPadCore
import SwiftUI

/// The popup while a finger is on Switch Apps: the notch grows to both sides, barely higher than it is, and small icons come out from
/// behind it to its left and right. Below hangs the name of the chosen one. It is there as soon as the finger touches, and its
/// ends stay where they are. If the chosen app has several windows, they drop down out of it like a tab: the black shape bulges down
/// below the icon, and one graphite shape is around the icon and its windows. Then the name is their title in there, and not a bubble.
///
/// The row is drawn when the finger comes down. From then on, only layers and one small piece of glass move. Having
/// SwiftUI go over the whole popup for every app took far longer than switching to it.
@MainActor
final class AppRow: NSObject {
    private let panel: NSPanel
    private var content = AppRowContent()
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

    /// What is on the screen, for `PerformanceRecorder`.
    var scene: String? { panel.isVisible ? isShown ? "Switch Apps" : isClosing ? "Switch Apps closing" : "Switch Apps without anything in it" : nil }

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
        panel.alphaValue = 1
    }

    /// The finger lifted, but the row stays until `hide()`.
    func letGo() {
        guard restingSince == nil else { return }
        restingSince = CACurrentMediaTime()
        content.letGo()
    }

    /// Goes back into the notch, once it has been there for a moment after the finger lifted. If the finger only rested, there is no
    /// choice to show any more, so that doesn't take a moment.
    func hide() {
        letGo()
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        guard isShown, let restingSince else { return close() }
        isClosing = true
        guard hasMoved else { return leave() }
        perform(#selector(leave), with: nil, afterDelay: max(0, restingSince + 0.45 - CACurrentMediaTime()))
    }

    @objc private func leave() {
        isShown = false
        content.leave()
        perform(#selector(close), with: nil, afterDelay: 0.9)
    }

    @objc private func close() {
        content.stop()
        content.vanish()
        panel.alphaValue = 0
        panel.orderOut(nil)
    }

    /// The panel goes across the whole screen, so that it never has to change its size for another row.
    private func draw(_ entries: [AppSwitcher.Entry]) {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
        else { return }
        let (notch, middle) = screen.popupNotch
        if content.notch != notch {
            content.stop()
            content = AppRowContent(notch: notch)
            panel.contentView = content
        }
        // Its middle is the middle of the notch.
        let frame = NSRect(
            x: (middle - screen.frame.width / 2).rounded(), y: screen.frame.maxY - AppRowContent.height, width: screen.frame.width,
            height: AppRowContent.height)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        ids = entries.map(\.app.id)
        content.draw(entries.map { AppSwitcher.shared.icon(of: $0.app) }, names: entries.map(\.app.name))
        countWindows()
    }

    /// Apps can answer when the row is already there.
    private func countWindows() { content.show(windowCounts: ids.map(AppSwitcher.shared.windowCount)) }
}

/// The black shape with the icons on it. A drop of glass is on the chosen icon, see `StickyDrop`. It leans a little toward the finger and
/// flows over to the next one. When the finger goes down to the windows, it flows down to the chosen one. The icon that it lets go
/// of is pulled along a little. All icons are always in front of it: one that went below it when another is chosen would blur from one
/// moment to the next.
///
/// Where there is no notch, the icons have no gap in the middle, and the shape comes out of the upper edge and melts back into it, see
/// `MeltingBody`.
///
/// `WindowsDemo` shows a small one in the settings.
@MainActor
final class AppRowContent: NSView {
    struct Windows {
        let app: pid_t
        let all: [AppWindows.Window]
        let icon: CGImage?
    }
    private final class Flipped: NSView { override var isFlipped: Bool { true } }

    /// With room for the windows and a shadow.
    static let height: CGFloat = 190
    /// The most room for an icon, and the part of it that the icon takes.
    private static let cell: CGFloat = 32, icon: CGFloat = 0.78
    /// Around the windows. Most of it is the black edge around the tab (`rim`).
    private static let margin: CGFloat = 9
    /// Around the icons: next to the notch and at the ends.
    private static let inner: CGFloat = 4, outer: CGFloat = 7
    /// How much further down than the notch it reaches.
    private static let lip: CGFloat = 5, rim: CGFloat = 5
    /// A window with its title.
    private static let window = CGSize(width: 104, height: WindowCard.size.height + WindowCard.titleHeight + WindowCard.gap + 2 * WindowCard.edge)
    private static let windowRadius: CGFloat = 13, narrowestWindow: CGFloat = 72

    let notch: Notch
    /// The black shape, in points from the middle of the upper edge.
    private let ground = Flipped(), stage = CALayer()
    private let body: NotchBody, melting: MeltingBody?
    /// What flows out of the row for the windows, with the same line of light along its edge.
    private let bulge = CAShapeLayer(), bulgeRim = CAShapeLayer(), bulgeShade = CAGradientLayer()
    private let dropGlass = LiquidBody(.drop)
    private let front = NSView()
    /// Behind the drop, whose ring it would cover.
    private let tabHost = NSView()
    /// Moves along with the drop, as a bubble below the row. The names in it stay where they are.
    private let nameplate = NSView()
    /// One for each app, drawn when the finger comes down: a new size of Apple's glass takes milliseconds.
    private var names: [String: NSHostingView<AppRowName>] = [:]
    private var texts: [String] = []
    /// The same name above the windows. It keeps its text while they go away.
    private let title = CALayer()
    /// Around the chosen icon and its windows, so that one sees whose windows these are.
    private let tab = CAShapeLayer()
    /// The middle of the icon that the windows come out of, from the middle of the row.
    private var tabStart: CGFloat = 0
    /// What the shapes were drawn for.
    private var drawn: [LiquidBox] = []
    /// 1 while the bubble is there. It becomes the title (`embedding`), and glides back to an app without windows.
    private var bubble = Follower(stiffness: 420, damping: 41), embedding = Follower(stiffness: 420, damping: 36)
    private var pop = Follower(stiffness: 520, damping: 30)
    private var icons: [CALayer] = []
    /// Below the icons, and moving along with them.
    private var dots: [WindowDots] = []
    private var cell = AppRowContent.cell

    /// How far it has come down out of the edge, and how far it has spread out to the sides.
    private var up = Follower(stiffness: 260, damping: 25), across = Follower(stiffness: 300, damping: 27)
    private var isOut = false
    /// The icon that is there first and stays until the end.
    private var keeper = 0

    /// Where the finger is. Nil when it has lifted.
    private var finger: Reach?
    private var choice = Choice(index: 0, count: 1)
    private var motion = RowMotion()
    private var drop = StickyDrop(size: AppRowContent.cell)
    /// Whether the drop was at the windows last time.
    private var wasAtWindows = false
    /// The name follows the drop, but not to the windows.
    private var name = Spring()
    private var namePlace = 0.0
    /// 1 while the finger is at the windows of an app. Then the others step back.
    private var dimming = Follower(stiffness: 420, damping: 41)

    /// The windows that are there, or were until they went back.
    private var windows: Windows?
    private var cards: [WindowCard] = []
    private var windowWidth = AppRowContent.window.width
    /// How far there is room for them, and where its ends are.
    private var open = Follower(stiffness: 420, damping: 32), cardsShown = Follower(stiffness: 420, damping: 41)
    private var left = Follower(stiffness: 520, damping: 40), right = Follower(stiffness: 520, damping: 40)
    /// Where the finger is among them, or was last.
    private var part: Reach?
    private var isAtWindows = false
    private var windowMotion = RowMotion()

    /// Only runs while something moves.
    private lazy var ticker = Ticker(for: self) { [weak self] in self?.step(by: $0) ?? false }
    /// For the demo in the settings, which has one clock for everything that moves there. Then it only moves with `drive`.
    var isDriven = false
    private var hasToMove = false

    private func move() {
        if isDriven { hasToMove = true } else { ticker.start() }
    }

    func drive(by seconds: Double) {
        if hasToMove { hasToMove = step(by: seconds) }
    }

    init(notch: Notch = Notch(size: CGSize(width: 190, height: 32), isReal: true)) {
        self.notch = notch
        body = NotchBody(notch: notch.size)
        melting = notch.isReal ? nil : MeltingBody()
        super.init(frame: .zero)
        // It is as black as the notch, also in light mode.
        appearance = NSAppearance(named: .darkAqua)
        ground.layer = CALayer()
        for view in [ground, tabHost, dropGlass, front, nameplate] as [NSView] {
            view.wantsLayer = true
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        for layer in [melting?.back ?? body.back, melting?.rim ?? body.rim] { stage.addSublayer(layer) }
        bulge.fillColor = .black
        bulge.shadowRadius = 16
        bulge.shadowOffset = CGSize(width: 0, height: 7)
        bulge.shadowOpacity = 0.45
        bulgeRim.fillColor = nil
        bulgeRim.lineWidth = 1
        bulgeRim.strokeColor = NSColor.white.withAlphaComponent(0.16).cgColor
        // Not at the edge of the screen.
        bulgeShade.colors = [NSColor.clear.cgColor, NSColor.black.cgColor]
        bulgeShade.startPoint = CGPoint(x: 0.5, y: 0)
        bulgeShade.endPoint = CGPoint(x: 0.5, y: 1)
        bulgeShade.locations = [NSNumber(value: Double(notch.size.height * 0.5 / Self.height)), NSNumber(value: Double(notch.size.height / Self.height))]
        bulgeRim.mask = bulgeShade
        for layer in [bulge, bulgeRim] { stage.addSublayer(layer) }
        title.zPosition = 2
        tab.fillColor = CGColor(srgbRed: 0.09, green: 0.09, blue: 0.098, alpha: 1)
        tab.strokeColor = NSColor.white.withAlphaComponent(0.14).cgColor
        tab.lineWidth = 1
        tabHost.layer?.addSublayer(tab)
        front.layer?.addSublayer(title)
        ground.layer?.addSublayer(stage)
    }

    required init?(coder: NSCoder) { nil }

    // MARK: Coming and going

    /// Another spring that goes on from where this one is.
    private static func follower(_ stiffness: Double, _ damping: Double, from old: Follower) -> Follower {
        var new = Follower(stiffness: stiffness, damping: damping)
        new.snap(to: old.value)
        return new
    }

    private func comeOut() {
        isOut = true
        if across.value < 0.05 { keeper = choice.index }
        (up, across) = (Self.follower(260, 25, from: up), Self.follower(300, 27, from: across))
        (up.goal, across.goal) = (1, 1)
    }

    /// Everything goes back into the notch, windows first.
    func leave() {
        guard isOut else { return }
        letGo()
        isOut = false
        show(nil)
        go(to: nil)
        keeper = choice.index
        (up, across) = (Self.follower(420, 40, from: up), Self.follower(386, 39.3, from: across))
        move()
    }

    /// Without a movement.
    func vanish() {
        isOut = false
        up.snap(to: 0)
        across.snap(to: 0)
    }

    /// On the way out, one movement starts before the one before it is over. Returns whether something still waits for its turn.
    private func takeTurns() -> Bool {
        guard !isOut else { return false }
        if open.value < 0.45 { across.goal = 0 }
        if across.goal == 0, across.value < 0.8 { up.goal = 0 }
        return across.goal != 0 || up.goal != 0
    }

    // MARK: A new row

    func draw(_ images: [CGImage?], names texts: [String]) {
        stop()
        // With many apps, they get smaller. There can be one more to the right of the notch than to the left.
        let seats = notch.isReal ? CGFloat(images.count + images.count % 2) : CGFloat(images.count)
        let room = bounds.width * 0.9 - gap - 2 * (Self.inner + Self.outer)
        cell = min(Self.cell, notch.size.height, room / max(seats, 1))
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
            let side = cell * Self.icon
            for (icon, image) in zip(icons, images) {
                icon.contents = image
                icon.bounds.size = CGSize(width: side, height: side)
            }
            for dots in dots { dots.position = CGPoint(x: side / 2, y: 0) }
            draw(texts)
        }
        reset()
        step(by: 0)
    }

    /// How many windows each app has.
    func show(windowCounts: [Int]) {
        withoutAnimation {
            for (dots, count) in zip(dots, windowCounts) { dots.show(count, scale: 0.68 * cell / Self.cell) }
        }
    }

    /// Everything goes straight to its place, without windows.
    private func reset() {
        motion.reset(count: icons.count, chosen: choice.index)
        withoutAnimation { cards.forEach { $0.removeFromSuperlayer() } }
        cards = []
        windows = nil
        isAtWindows = false
        part = nil
        open.snap(to: 0)
        dimming.snap(to: 0)
        drop = StickyDrop(size: cell)
        wasAtWindows = false
        name = Spring()
        namePlace = Double(choice.index)
        bubble.snap(to: 1)
        embedding.snap(to: 0)
        pop.snap(to: 1)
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

    /// The bubble turns into the title of the windows, or the title into the bubble below the icon.
    private func moveName(toWindows hasWindows: Bool) {
        if hasWindows {
            // In a new row, the title comes with the windows.
            if across.value < 0.05 {
                bubble.snap(to: 0)
                embedding.snap(to: 1)
            }
            if texts.indices.contains(choice.index) { drawTitle(texts[choice.index]) }
        } else if bubble.goal == 0 {
            // It starts where the title is.
            pop.snap(to: 0.3)
            pop.goal = 1
            name = Spring()
            namePlace = Double(choice.index)
        }
        bubble.goal = hasWindows ? 0 : 1
        embedding.goal = hasWindows ? 1 : 0
    }

    private func drawTitle(_ text: String) {
        let style = NSMutableParagraphStyle(), size = CGSize(width: AppRowName.widest, height: 16)
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        withoutAnimation {
            title.contents = Picture.text(
                NSAttributedString(string: text, attributes: [.font: AppRowName.font, .paragraphStyle: style]), size: size, color: .white,
                scale: window?.backingScaleFactor ?? 2)
            title.bounds.size = size
        }
    }

    // MARK: Following the finger

    func show(_ reach: Reach, _ new: Windows?, _ part: Reach?, isNew: Bool) {
        let isSwitched = isNew || reach.choice.index != choice.index
        let isOther = isSwitched || new?.app != (open.goal > 0 ? windows?.app : nil) || new.map { $0.all != windows?.all } ?? false
        // The finger rests.
        guard isOther || reach != finger || part != self.part || (part != nil) != isAtWindows || reach.past != 0 || part?.past ?? 0 != 0
        else { return }
        finger = reach
        choice = reach.choice
        if isSwitched { withoutAnimation { showName() } }
        if isNew {
            reset()
            comeOut()
        }
        motion.push(by: reach.past)
        if isOther { show(new) }
        go(to: part)
        // The first picture doesn't wait for the screen.
        if isSwitched { step(by: 0) }
        move()
    }

    /// The drop settles on what is chosen.
    func letGo() {
        guard finger != nil else { return }
        finger = nil
        move()
    }

    /// Doesn't keep the pictures of the windows either.
    func stop() {
        ticker.stop()
        hasToMove = false
        withoutAnimation { cards.forEach { $0.removeFromSuperlayer() } }
        cards = []
        windows = nil
    }

    /// Makes room for windows, takes it back, or goes over to those of another app.
    private func show(_ new: Windows?) {
        open.goal = new == nil ? 0 : 1
        // On the way out, the title goes with the windows.
        if isOut { moveName(toWindows: new != nil) }
        guard let new else { return }
        let isClosed = open.value < 0.05
        if isClosed || new.app != windows?.app || new.all != windows?.all { drawCards(of: new) }
        windows = new
        // Below its app, and only as wide as it has to be. It may reach past the end of the row, but not past that of the screen.
        let name = texts.indices.contains(choice.index) ? AppRowName.width(of: texts[choice.index]) : 0, icon = x(Double(choice.index) + 0.5)
        var half = max(CGFloat(new.all.count) * windowWidth, name) / 2 + Self.margin
        for side in [rowHalf - abs(icon - bounds.midX), rowHalf + abs(icon - bounds.midX)] {
            // Almost where the row ends would look like a dent.
            if 0..<16 ~= side - half { half = side } else if 0..<14 ~= half - side { half = side + 14 }
        }
        let middle = min(max(icon, half + 8), max(bounds.width - half - 8, bounds.midX))
        left.goal = middle - half
        right.goal = middle + half
        if isClosed {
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
        withoutAnimation {
            // The room for them goes on to the next app at once, so those of the one before can't stay to fade out.
            cards.forEach { $0.removeFromSuperlayer() }
            cards = new.all.map { WindowCard($0, icon: new.icon, in: size, scale: scale) }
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

    /// Down to the windows or back up again.
    private func go(to new: Reach?) {
        let isNow = new.map { cards.indices.contains($0.choice.index) } ?? false
        if isNow { part = new }
        if let past = new?.past { windowMotion.push(by: past) }
        guard isNow != isAtWindows else { return }
        isAtWindows = isNow
        if isAtWindows { windowMotion.reset(count: cards.count, chosen: -1) }
        dimming.goal = isAtWindows ? 1 : 0
    }

    // MARK: Where everything is. Heights are measured down from the upper edge.

    /// Between the icons to the left and to the right.
    private var gap: CGFloat { notch.isReal ? notch.size.width : 0 }
    /// How many icons are to the left of the notch.
    private var before: Int { icons.count / 2 }
    /// How many fit on each side. With an odd number, there is one more to the right.
    private var seats: Int { icons.count - before }
    /// Where a place in the row is. 0 is the left edge of the first icon's cell.
    private func x(_ place: Double) -> CGFloat {
        guard notch.isReal else { return bounds.midX + (CGFloat(place) - CGFloat(icons.count) / 2) * cell }
        let way = (CGFloat(place) - CGFloat(before)) * cell
        guard place < Double(before) else { return bounds.midX + gap / 2 + Self.inner + way }
        // Both sides are as wide, and the icons are in the middle of theirs.
        return bounds.midX - gap / 2 - Self.inner + way - CGFloat(seats - before) * cell / 2
    }
    /// The same for the windows.
    private func windowX(_ place: Double) -> CGFloat {
        tabMiddle + (CGFloat(place) - CGFloat(cards.count) / 2) * windowWidth
    }
    /// From the middle to the ends of the black shape without windows.
    private var rowHalf: CGFloat {
        (notch.isReal ? gap / 2 + Self.inner + CGFloat(seats) * cell : CGFloat(icons.count) * cell / 2) + Self.outer
    }

    private var middle: CGFloat { notch.size.height / 2 }
    private var rowEnd: CGFloat { notch.size.height + Self.lip }
    private var bubbleMiddle: CGFloat { rowEnd + AppRowName.gap + AppRowName.height / 2 }
    private var titleMiddle: CGFloat { rowEnd + 13 }
    private var windowMiddle: CGFloat { titleMiddle + 10 + Self.window.height / 2 }
    /// How far down the black shape reaches now.
    private var end: CGFloat {
        let closed = notch.isReal ? notch.closed.height : HangingShape.gone.height
        return mix(closed, rowEnd, up.value)
    }
    /// The same where the windows are.
    private var windowsEnd: CGFloat { mix(end, windowMiddle + Self.window.height / 2 + Self.margin, max(open.value, 0)) }
    /// The middle of the windows.
    private var tabMiddle: CGFloat { (left.value + right.value) / 2 }
    private var windowEnds: (left: CGFloat, right: CGFloat) {
        // First it comes out of the icon, and then it gets wide.
        let wide = clamp((open.value - 0.1) / 0.7), start = bounds.midX + tabStart
        return (mix(start - cell / 2 - Self.rim, left.value, wide), mix(start + cell / 2 + Self.rim, right.value, wide))
    }

    /// While it comes out, the row is folded up behind the notch.
    private func fold(_ x: CGFloat) -> CGFloat {
        let least = min((notch.isReal ? notch.size.width - 50 : 2 * HangingShape.gone.half) / (2 * rowHalf), 1)
        return bounds.midX + (x - bounds.midX) * mix(least, 1, across.value)
    }
    /// To the coordinates of the view.
    private func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: bounds.height - y) }

    private func mix(_ a: CGFloat, _ b: CGFloat, _ share: CGFloat) -> CGFloat { a + (b - a) * share }
    private func clamp(_ value: Double) -> Double { min(max(value, 0), 1) }

    // MARK: Moving

    /// Where the drop belongs, and where the finger pulls it. To the windows, it first goes down through the tab and then to the side.
    private var hold: StickyDrop.Hold {
        let icon = StickyDrop.Point(x: x(Double(choice.index) + 0.5), y: middle)
        guard isAtWindows, let part else {
            let pull = StickyDrop.Point(
                x: (finger.map { Self.pull($0, by: motion.push) } ?? 0) * cell,
                // The windows already pull at it while the finger is still on its way there.
                y: open.goal > 0 ? Self.sticky(finger?.climb ?? 0) * cell * 0.3 : 0)
            return .init(thing: choice.index, place: icon, pull: pull, isPulled: finger != nil)
        }
        let window = StickyDrop.Point(x: windowX(Double(part.choice.index) + 0.5), y: windowMiddle)
        let back = Self.sticky(finger == nil ? 0 : part.climb)
        let pull = StickyDrop.Point(
            x: (finger == nil ? 0 : Self.pull(part, by: windowMotion.push)) * windowWidth * (1 - back) + (icon.x - window.x) * 0.2 * back,
            y: -back * Self.window.height * 0.27)
        return .init(thing: 1000 + part.choice.index, place: window, pull: pull, isPulled: finger != nil)
    }

    /// How far the finger pulls the drop to the side, as a part of the room for one of them. At first, it hardly gives.
    private static func pull(_ reach: Reach, by push: Double) -> Double {
        let lean = min(max(reach.position - Double(reach.choice.index) - 0.5, -0.6), 0.6)
        return (lean < 0 ? -1 : 1) * pow(abs(lean), 1.3) * 0.5 + push * 0.1
    }

    private static func sticky(_ share: Double) -> Double { pow(min(max(share, 0), 1), 1.4) }

    /// The drop's size there: like an icon in the row, and like a window at the windows.
    private func box(at point: StickyDrop.Point) -> LiquidBox {
        let way = clamp((point.y - middle) / (windowMiddle - middle)), share = way * way * (3 - 2 * way)
        return LiquidBox(
            x: point.x, y: point.y, width: mix(cell, windowWidth, share), height: mix(cell, Self.window.height, share),
            radius: mix(cell * 0.29, Self.windowRadius, share))
    }

    /// Returns whether anything still has to move.
    @discardableResult
    private func step(by time: Double) -> Bool {
        guard icons.indices.contains(choice.index) else { return false }
        // The windows wait until the row is there.
        let ready = isOut && across.value < 0.7 ? 0 : time
        for path in [\AppRowContent.open, \.cardsShown] { self[keyPath: path].step(by: ready) }
        let isWaiting = takeTurns()
        for path in [\AppRowContent.up, \.across, \.dimming, \.left, \.right, \.bubble, \.embedding, \.pop] { self[keyPath: path].step(by: time) }
        motion.step(by: time, chosen: choice.index)
        windowMotion.step(by: time, chosen: isAtWindows ? part?.choice.index ?? -1 : -1)
        let hold = hold
        drop.step(by: time, hold, isLevel: (hold.thing >= 1000) == wasAtWindows)
        wasAtWindows = hold.thing >= 1000
        let place = Double(choice.index)
        if place != namePlace {
            // It may be a longer way, past the notch.
            name.jump(by: x(namePlace + 0.5) - x(place + 0.5), stiffness: 900, damping: 45)
            namePlace = place
        }
        name.step(by: time)
        withoutAnimation {
            moveBody()
            moveDrop()
            moveIcons()
            moveName()
            moveCards()
        }
        return isWaiting || up.isMoving || across.isMoving || dimming.isMoving || motion.isMoving || drop.isMoving || !name.isAtRest
            || open.isMoving || open.goal > 0 && (left.isMoving || right.isMoving || cardsShown.isMoving)
            || bubble.isMoving || embedding.isMoving || pop.isMoving
            || windowMotion.isMoving
    }

    private func moveBody() {
        stage.position = CGPoint(x: bounds.midX, y: 0)
        let closed = notch.isReal ? notch.closed.width / 2 : HangingShape.gone.half
        // With only a few apps, the windows can need more room than the row.
        let half = mix(closed, rowHalf, across.value)
        let start = -half, width = 2 * half
        let radius = mix(9, 13, clamp(across.value * 1.5))
        moveBulge(start, width, radius)
        guard let melting else { return body.move(to: CGRect(x: start, y: 0, width: width, height: end), radius: radius, with: nil) }
        let gone = HangingShape.gone, melt = 1 - clamp(across.value)
        melting.set(HangingShape(half: width / 2, height: end, radius: mix(radius, gone.radius, melt), flare: mix(8, gone.flare, melt)))
        stage.opacity = Float(clamp(end / 4))
    }

    /// The room for the windows drops out of the row below their icon and flows together with it, and the tab lies on top.
    private func moveBulge(_ start: CGFloat, _ width: CGFloat, _ radius: CGFloat) {
        // On to an app without windows, it goes back into the one it came from.
        if open.goal > 0 || !isOut { tabStart = fold(x(namePlace + 0.5)) + name.distance - bounds.midX }
        let isThere = open.value > 0.01
        for layer in [bulge, bulgeRim, tab] { layer.isHidden = !isThere }
        guard isThere else { return }
        func box(_ left: CGFloat, _ right: CGFloat, _ top: CGFloat, _ end: CGFloat, _ radius: CGFloat) -> LiquidBox {
            LiquidBox(x: (left + right) / 2, y: (top + end) / 2, width: right - left, height: end - top, radius: radius)
        }
        // They go on above the edge of the screen, so that they have no corners there.
        let above: CGFloat = -40, rim = Self.rim, low = windowsEnd
        let (left, right) = (windowEnds.left - bounds.midX, windowEnds.right - bounds.midX)
        var black = [box(start, start + width, above, end, radius), box(left, right, min(rowEnd - rim, low), low, 18)]
        // Below the row it has no round corners at the top. Only what reaches past the end of the row does.
        let (first, last) = (max(left, start), min(right, start + width))
        if last > first { black.append(box(first, last, above, max(end, low), 18)) }
        let inside = max(low - rim, rowEnd)
        let gray = [
            box(tabStart - cell / 2 + 0.5, tabStart + cell / 2 - 0.5, middle - cell / 2 + 1, min(rowEnd + 8, inside), 9),
            box(left + rim, right - rim, rowEnd, inside, 14),
        ]
        tab.opacity = Float(clamp(open.value * 3))
        // While the finger only moves among the windows, all of this stays the same.
        guard black + gray != drawn else { return }
        drawn = black + gray
        let shape = Self.path(around: black, step: 3) { CGPoint(x: $0.x, y: $0.y) }
        bulge.path = shape
        bulge.shadowPath = shape
        bulgeRim.path = shape
        bulgeShade.frame = CGRect(x: -bounds.midX, y: 0, width: bounds.width, height: Self.height)
        tab.path = Self.path(around: gray, step: 2.5) { point(bounds.midX + $0.x, $0.y) }
    }

    private static func path(around boxes: [LiquidBox], step: Double, _ place: (LiquidOutline.Point) -> CGPoint) -> CGPath {
        let path = CGMutablePath()
        for line in LiquidOutline.lines(around: boxes, blend: 14, step: step) {
            path.addLines(between: line.map(place))
            path.closeSubpath()
        }
        return path
    }

    private func moveDrop() {
        var shape = drop.shape(box)
        shape.x = fold(shape.x)
        // On the way out, the black shape can be gone from below it.
        dropGlass.alphaValue = clamp((across.value - 0.3) / 0.4) * clamp(((shape.y > rowEnd ? windowsEnd : end) - shape.y - shape.halfHeight + 2) / 4)
        // The tab is around the icon already.
        if !isAtWindows, shape.y < rowEnd { dropGlass.alphaValue *= 1 - clamp(open.value * 2) }
        shape.y = bounds.height - shape.y
        dropGlass.flow(around: [shape])
    }

    /// The drop tugs at what it is leaving, which then swings back. `reach` is about how big that is.
    private func tug(at place: CGPoint, reach: CGFloat) -> CGSize {
        let tail = drop.tail, body = drop.body
        let (x, y) = ((tail.x - place.x) / reach, (tail.y - place.y) / reach), share = exp(-(x * x + y * y) * 4)
        func most(_ way: Double) -> Double { min(max(way * 0.17, -10), 10) * share }
        return CGSize(width: most(body.x - tail.x), height: most(body.y - tail.y))
    }

    private func moveIcons() {
        let pull = isAtWindows ? .init(x: 0, y: 0) : hold.pull
        // Without a notch, the shape has to be there first.
        let inside = clamp((end - middle) / 12)
        for (index, icon) in icons.enumerated() {
            let place = CGPoint(x: x(Double(index) + 0.5), y: middle), isKeeper = index == keeper
            // The chosen one leans a little toward the finger.
            let tug = tug(at: place, reach: cell), lean = index == choice.index ? 0.14 : 0
            icon.position = point(fold(place.x) + tug.width + pull.x * lean, place.y + tug.height + pull.y * lean)
            let scale = (1 + 0.07 * motion.swelling[index].value) * mix(isKeeper ? 0.8 : 0.6, 1, clamp(across.value))
            icon.transform = CATransform3DMakeScale(scale, scale, 1)
            // Those far from it come last.
            let far = Double(abs(index - keeper)) / Double(max(icons.count, 2))
            let shown = isKeeper ? 1 : clamp((across.value - 0.1 - 0.25 * far) / 0.4)
            icon.opacity = Float(shown * inside * (index == choice.index ? 1 : mix(1, 0.4, clamp(dimming.value))))
            icon.zPosition = isKeeper ? 0.5 : 0
        }
    }

    private func moveName() {
        let pull = isAtWindows ? 0 : hold.pull.x * 0.2, icon = fold(x(namePlace + 0.5)) + name.distance + pull
        let place = CGPoint(x: mix(icon, tabMiddle, embedding.value), y: mix(bubbleMiddle, titleMiddle, embedding.value))
        // On whole points, so that the text stays sharp. When it pops up, it grows from its middle.
        let label = point(place.x, place.y), scale = mix(0.6, 1, pop.value)
        if let layer = nameplate.layer {
            let middle = CGPoint(x: bounds.width * (0.5 - layer.anchorPoint.x), y: bounds.height * (0.5 - layer.anchorPoint.y))
            var move = CATransform3DMakeScale(scale, scale, 1)
            move.m41 = (label.x - bounds.midX).rounded() + middle.x * (1 - scale)
            move.m42 = (label.y - bounds.midY).rounded() + middle.y * (1 - scale)
            layer.transform = move
        }
        nameplate.alphaValue = clamp((across.value - 0.55) / 0.35) * clamp(bubble.value)
        // The title is there as soon as the black shape is behind it, and goes back up with it.
        // Where a bubble comes out of it instead, it makes room.
        let isGoing = open.goal == 0, spot = point(isGoing ? mix(bounds.midX + tabStart, tabMiddle, clamp(open.value)) : place.x, isGoing ? mix(rowEnd, titleMiddle, open.value) : place.y)
        title.position = CGPoint(x: spot.x.rounded(), y: spot.y.rounded())
        title.opacity = Float(isGoing ? clamp((open.value - 0.35) / 0.4) * (isOut ? 1 - clamp(bubble.value * 3) : 1) : clamp((windowsEnd - place.y - 4) / 8))
    }

    private func moveCards() {
        // They come out of the icon, once the name has passed.
        let shown = min(open.value, max(cardsShown.value, 0)), far = min(max((open.value - 0.18) / 0.82, 0), 1.05)
        let opacity = Float(clamp((shown - 0.5) / 0.4)), pull = isAtWindows ? hold.pull : .init(x: 0, y: 0)
        for (index, card) in cards.enumerated() {
            let swelling = windowMotion.swelling.indices.contains(index) ? windowMotion.swelling[index].value : 0
            let place = CGPoint(
                x: mix(bounds.midX + tabStart, windowX(Double(index) + 0.5), far), y: mix(middle, windowMiddle, min(open.value * 1.12, 1)))
            let tug = tug(at: place, reach: windowWidth), lean = isAtWindows && index == part?.choice.index ? 0.08 : 0
            // On whole points, so that the title stays sharp.
            let spot = point(place.x + tug.width * 0.8 + pull.x * lean, place.y + tug.height * 0.8 + pull.y * lean)
            card.position = CGPoint(x: spot.x.rounded(), y: spot.y.rounded())
            card.zPosition = 1
            let scale = mix(0.5, 1, min(open.value, 1))
            card.transform = CATransform3DMakeScale(scale, scale, 1)
            card.picture.transform = CATransform3DMakeScale(1 + 0.07 * swelling, 1 + 0.07 * swelling, 1)
            card.opacity = opacity
        }
    }
}

/// The name of an app in a small drop of glass.
private struct AppRowName: View {
    /// The gap is between it and the row.
    static let height: CGFloat = 24, gap: CGFloat = 5
    static let widest: CGFloat = 280, font = NSFont.systemFont(ofSize: size, weight: .semibold)
    private static let size: CGFloat = 12, edge: CGFloat = 11
    var text: String

    static func width(of text: String) -> CGFloat {
        min((text as NSString).size(withAttributes: [.font: font]).width + 2 * edge, widest)
    }

    var body: some View {
        Text(text)
            .font(.system(size: Self.size, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, Self.edge)
            .frame(height: Self.height)
            .panelGlass(in: Capsule())
            .overlay(GlassRim(shape: Capsule()))
            .frame(maxWidth: Self.widest)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
