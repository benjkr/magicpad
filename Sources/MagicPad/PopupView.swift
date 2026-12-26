import AppKit
import MagicPadCore

/// Everything on the popup: the cover, symbols, text and the bar. These are only layers. On something black, Core
/// Animation moves them. On glass, they follow `Liquid`.
@MainActor
final class PopupView: NSView {
    /// Something that is only there at times.
    private final class Element {
        let layer: CALayer
        var isShown = false
        /// What its picture was drawn for.
        var drawn: AnyHashable?
        var text: String?

        init(_ layer: CALayer = CALayer()) { self.layer = layer }
    }

    /// What the popup cuts off at its edge.
    private final class Contents {
        let layer = CALayer(), edge = CALayer()
        /// Text, symbols and the bar. They come into focus once there is room for them.
        let inside = CALayer()
        /// They come out from behind the cover, and not from below it.
        private let shade = CAGradientLayer()

        init(_ place: CGRect, blur: Any?) {
            for layer in [layer, inside] {
                layer.anchorPoint = .zero
                layer.bounds = place
                layer.position = place.origin
            }
            edge.backgroundColor = .black
            layer.mask = edge
            layer.addSublayer(inside)
            if let blur { inside.filters = [blur] }
            shade.colors = [NSColor.clear.cgColor, NSColor.black.cgColor]
            shade.startPoint = CGPoint(x: 0, y: 0.5)
            shade.endPoint = CGPoint(x: 8 / place.width, y: 0.5)
            shade.anchorPoint = .zero
            shade.bounds.size = CGSize(width: place.width, height: place.height)
        }

        /// `cover` is where the right edge of the cover is, if there is one.
        func start(after cover: CGFloat?) {
            guard let cover else { return inside.mask = nil }
            if inside.mask == nil { inside.mask = shade }
            shade.position = CGPoint(
                x: cover + 2 - (inside.position.x - inside.bounds.minX), y: inside.bounds.minY)
        }
    }

    private let design: PopupDesign
    private let notch: CGSize
    private let liquid: Liquid?
    private let black: NotchBody?

    /// Holds everything, and fades and grows as a whole in the corner of the screen.
    private let stage = CALayer()
    private let main: Contents

    private let bar = LevelBar()
    private let glow = Element(), cover = Element(), icon = Element(), arrow = Element()
    private let title = Element(), artist = Element(), value = Element()
    private let level: Element
    /// Lies in the cover, whose round corners cut it off when another one pushes it out.
    private let picture = CALayer()

    private var state = PopupState()
    private var layout = PopupLayout()
    /// Which way the songs go. Nil if another one started by itself.
    private var direction: Skip?
    private(set) var isOpen = false
    private var openedAt = 0.0
    /// Whatever arrives this early, like the name of the song, comes out of the notch with the rest.
    private var isEarly: Bool { CACurrentMediaTime() - openedAt < 0.3 }

    /// `anchor` is where the layouts are measured from.
    init(_ design: PopupDesign, notch: CGSize, size: CGSize, anchor: CGPoint, liquid: Liquid?) {
        self.design = design
        self.notch = notch
        self.liquid = liquid
        black = liquid == nil ? NotchBody(notch: notch) : nil
        level = Element(bar.layer)
        let place = CGRect(origin: CGPoint(x: -anchor.x, y: -anchor.y), size: size)
        main = Contents(place, blur: liquid == nil ? nil : Self.blur())
        super.init(frame: CGRect(origin: .zero, size: size))
        let host = CALayer()
        layer = host
        wantsLayer = true

        host.addSublayer(stage)
        stage.bounds = place
        stage.anchorPoint = CGPoint(x: anchor.x / size.width, y: anchor.y / size.height)
        stage.position = anchor
        stage.opacity = 0
        if let black { stage.addSublayer(black.back) }
        stage.addSublayer(main.layer)
        if let black {
            stage.addSublayer(black.rim)
            main.edge.cornerCurve = .continuous
            main.edge.anchorPoint = CGPoint(x: 0.5, y: 0)
            main.edge.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        }

        for element in [glow, cover] { main.layer.insertSublayer(element.layer, below: main.inside) }
        for element in [level, icon, arrow, title, artist, value] { main.inside.addSublayer(element.layer) }
        for element in elements { element.layer.opacity = 0 }
        for element in [title, artist, value] { element.layer.anchorPoint = .zero }
        cover.layer.masksToBounds = true
        cover.layer.cornerCurve = .continuous
        cover.layer.borderWidth = 1
        cover.layer.addSublayer(picture)
        picture.contentsGravity = .resizeAspectFill
        picture.minificationFilter = .trilinear
        layout = closed
        updateColors()
        liquid?.onStep = { [weak self] in self?.follow() }
    }

    required init?(coder: NSCoder) { nil }

    /// So that y goes down in the layers too.
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateColors()
    }

    /// Everything that comes and goes.
    private var elements: [Element] { [glow, cover, level, icon, arrow, title, artist, value] }

    // MARK: Showing something

    func show(_ new: PopupState, isSkip: Bool = false) {
        let old = state, isOpening = !isOpen
        let next = design.layout(new, notch: notch)
        state = new
        isOpen = true
        if isOpening { openedAt = CACurrentMediaTime() }
        // The level follows the finger, with as little to do as possible.
        bar.level = new.level
        if case .skip(let skip) = new.status { direction = skip } else if isOpening { direction = nil }
        withoutAnimation {
            if new.song?.id != old.song?.id { drawSong(replacing: isOpening ? nil : old.song) }
            if isOpening || next != layout || new.status != old.status {
                layout = next
                draw(isOpening: isOpening)
                arrange(
                    isOpening ? (black == nil ? nil : .open) : black != nil && isEarly ? .open : Self.motion(to: new.status),
                    isOpening: isOpening)
            } else {
                draw(isOpening: false)
            }
            if isSkip { nudge() }
        }
        if !isOpening { react(from: old, to: new, isSkip: isSkip) }
    }

    /// Goes back to where it came from. Until that is over, it can turn around at any time.
    func hide() {
        guard isOpen else { return }
        isOpen = false
        withoutAnimation {
            if let liquid {
                stage.fade(to: 0, for: 0.25)
                zoom(to: 0.94, for: 0.25)
                liquid.close()
            }
            guard let black else { return }
            if let place = layout.bar { bar.show(barSymbol, at: start(of: place), animated: true) }
            layout = closed
            black.move(to: layout.body, radius: layout.radius, with: .close)
            main.edge.move(to: layout.body, radius: layout.radius, with: .close)
            for element in elements where element.isShown {
                if element !== level, element !== glow {
                    let place = start(of: element.layer.frame, isText: isText(element))
                    element.layer.move(to: place, with: .close)
                    if element === cover { fitPicture(place.size, .close) }
                }
                hide(element, for: element === cover ? 0.2 : 0.1)
            }
            stage.fade(to: 0, for: 0.08, after: 0.34)
        }
    }

    /// Hidden behind the notch.
    private var closed: PopupLayout {
        var layout = PopupLayout()
        layout.body = CGRect(x: -notch.width / 2 + 4, y: 0, width: max(notch.width - 8, 0), height: max(notch.height - 3, 0))
        layout.radius = 9
        return layout
    }

    private static func motion(to status: PopupState.Status) -> Motion {
        if case .level = status { return .unfold }
        return .fold
    }

    /// Glass gives way to what the finger does.
    private func react(from old: PopupState, to new: PopupState, isSkip: Bool) {
        guard let liquid else { return }
        switch new.status {
        case .level:
            // It bumps into the end.
            guard case .level = old.status, old.level != new.level else { return }
            if new.level >= 1 || new.level <= 0 { liquid.push(width: 190) }
        case .playback: if new.status != old.status { liquid.push(height: -190) }
        case .skip(let skip): if isSkip { liquid.push(x: skip == .next ? 260 : -260, width: 120) }
        case .message: break
        }
    }

    // MARK: Moving

    private func arrange(_ motion: Motion?, isOpening: Bool) {
        if isOpening {
            stage.fade(to: 1, for: liquid == nil ? 0 : 0.1)
            if liquid != nil { zoom(to: 1, for: 0.1) }
        }
        black?.move(to: layout.body, radius: layout.radius, with: motion)
        if black != nil { main.edge.move(to: layout.body, radius: layout.radius, with: motion) }

        let delay = motion == nil ? 0 : isOpening ? 0.05 : 0.06
        // The cover comes out of the notch first, right where the text is then.
        let textDelay = black != nil && isEarly ? 0.12 : delay
        place(glow, at: layout.glows ? layout.body : nil, motion, after: 0, isOpening)
        place(cover, at: layout.cover.map(paused), motion, after: 0, isOpening)
        place(icon, at: layout.icon.flatMap { frame(of: icon, $0) }, motion, after: delay, isOpening)
        place(arrow, at: layout.arrow.flatMap { frame(of: arrow, $0) }, motion, after: delay, isOpening)
        place(title, at: layout.title?.frame, motion, after: textDelay, isOpening)
        place(artist, at: layout.artist?.frame, motion, after: textDelay, isOpening)
        place(value, at: layout.value?.frame, motion, after: delay, isOpening)

        if let place = layout.bar {
            let isHidden = !level.isShown && (level.layer.presentation()?.opacity ?? 0) < 0.03
            let grows = black != nil && isEarly
            if isHidden, grows { bar.show(barSymbol, at: start(of: place), animated: false) }
            bar.show(barSymbol, at: place, animated: motion != nil && (!isHidden || grows))
        }
        place(level, at: layout.bar == nil ? nil : .zero, motion, after: 0, isOpening)

        guard let liquid else { return }
        liquid.coverSize.goal = isPaused ? 0.88 : 1
        if isOpening { liquid.coverSize.value = 1 }
        // Without a bounce, the edge never cuts off the symbol next to it.
        liquid.go(to: layout.body, motion.map { Motion(response: $0.response, damping: 1) })
    }

    /// Lets everything go along with the glass.
    private func follow() {
        guard let liquid else { return }
        withoutAnimation {
            let frame = liquid.frame, place = main.inside.bounds.origin
            main.edge.frame = frame
            main.edge.cornerRadius = min(frame.width, frame.height) / 2
            main.inside.position = CGPoint(x: place.x + liquid.shift, y: place.y)
            main.inside.opacity = Float(liquid.reveal)
            main.inside.setValue((1 - liquid.reveal) * 9, forKeyPath: "filters.blur.inputRadius")
            guard let rest = layout.cover else { return main.start(after: nil) }
            // Stays on the left.
            let full = rest.width * min(frame.height / layout.body.height, 1.1)
            let inset = max(min(rest.minX - layout.body.minX, (frame.width - full) / 2), 0)
            let side = full * liquid.coverSize.value
            cover.layer.move(
                to: CGRect(x: frame.minX + inset + (full - side) / 2, y: frame.midY - side / 2, width: side, height: side),
                radius: coverRadius(rest.width) * side / rest.width, with: nil)
            fitPicture(CGSize(width: side, height: side), nil)
            main.start(after: frame.minX + inset + full)
        }
    }

    private func place(
        _ element: Element, at frame: CGRect?, _ motion: Motion?, after delay: Double, _ isOpening: Bool
    ) {
        guard let frame else { return hide(element, for: motion == nil ? 0 : 0.1) }
        let layer = element.layer, isCover = element === cover
        let radius = isCover ? coverRadius(frame.width) : nil
        // The glass takes it along.
        let isCarried = liquid != nil && isCover
        if !element.isShown {
            // Unless it is still on its way back.
            if !isCarried, (layer.presentation()?.opacity ?? 0) < 0.03 || motion == nil {
                let start = element === glow || element === level || liquid != nil ? frame
                    : isEarly ? start(of: frame, isText: isText(element))
                    : frame.offsetBy(dx: 0, dy: -5)
                layer.move(to: start, radius: radius, with: nil)
                if isCover { fitPicture(start.size, nil) }
            }
            layer.fade(to: 1, for: motion == nil ? 0 : isCover ? 0.12 : 0.16, after: delay)
        }
        element.isShown = true
        guard !isCarried else { return }
        // Text moves, but it is never stretched.
        if isText(element) { layer.bounds.size = frame.size }
        layer.move(to: frame, radius: radius, with: motion)
        if isCover { fitPicture(frame.size, motion) }
    }

    private func hide(_ element: Element, for duration: Double) {
        guard element.isShown else { return }
        element.isShown = false
        element.layer.fade(to: 0, for: duration)
    }

    private func isText(_ element: Element) -> Bool { element === title || element === artist || element === value }

    private func coverRadius(_ side: CGFloat) -> CGFloat {
        (side * 0.24).rounded()
    }

    private func fitPicture(_ size: CGSize, _ motion: Motion?) {
        picture.move(to: CGRect(origin: .zero, size: size), with: motion)
    }

    /// Where something comes from: the notch.
    private func start(of frame: CGRect, isText: Bool) -> CGRect {
        if isText { return frame.offsetBy(dx: 0, dy: -12) }
        let inside = max(notch.width / 2 - 20, 0), size = CGSize(width: frame.width * 0.5, height: frame.height * 0.5)
        return CGRect(
            x: min(max(frame.midX, -inside), inside) - size.width / 2,
            y: min(frame.midY, notch.height / 2) - size.height / 2, width: size.width, height: size.height)
    }

    /// The bar comes from the notch too, and stays as far above the bottom edge as it is later.
    private func start(of place: LevelBar.Place) -> LevelBar.Place {
        let inside = max(notch.width / 2 - 20, 0), width = min(place.bar.width, max(notch.width - 60, 0))
        var start = place
        start.bar = CGRect(
            x: place.bar.midX / 2 - width / 2, y: place.bar.minY - max(layout.body.height - closed.body.height, 0),
            width: width, height: place.bar.height)
        start.symbol = CGPoint(x: min(max(place.symbol.x, -inside), inside), y: min(place.symbol.y, notch.height / 2))
        start.scale = place.scale / 2
        return start
    }

    /// What the bar has folded up into.
    private var barSymbol: PlaybackSymbol? {
        if case .playback(let symbol) = state.status { return symbol }
        return nil
    }

    private var isPaused: Bool {
        if case .playback(let symbol) = state.status { return symbol == .pause }
        return false
    }

    /// Like in Apple's Music, the cover is a little smaller while it is paused.
    private func paused(_ frame: CGRect) -> CGRect {
        isPaused && liquid == nil ? frame.insetBy(dx: frame.width * 0.06, dy: frame.height * 0.06) : frame
    }

    /// The arrow gives a push into its direction.
    private func nudge() {
        guard case .skip(let skip) = state.status else { return }
        let way = (layout.arrow?.size ?? 18) * (skip == .next ? 0.3 : -0.3)
        let nudge = CAKeyframeAnimation(keyPath: "position.x")
        nudge.values = [0, way, 0]
        nudge.keyTimes = [0, 0.35, 1]
        nudge.timingFunctions = [.init(name: .easeOut), .init(name: .easeInEaseOut)]
        nudge.duration = 0.32
        nudge.isAdditive = true
        arrow.layer.add(nudge, forKey: "nudge")
    }

    private func zoom(to scale: CGFloat, for duration: Double) {
        let change = CABasicAnimation(keyPath: "transform.scale")
        change.fromValue = stage.presentation()?.value(forKeyPath: "transform.scale") ?? (scale == 1 ? 0.94 : 1)
        change.toValue = scale
        change.duration = duration
        change.timingFunction = CAMediaTimingFunction(name: .easeOut)
        stage.transform = CATransform3DMakeScale(scale, scale, 1)
        stage.add(change, forKey: "zoom")
    }

    /// The same private filter as in `LiveBlur`. Without it, things only fade.
    private static func blur() -> Any? {
        let make = NSSelectorFromString("filterWithType:")
        guard let type = NSClassFromString("CAFilter") as? NSObject.Type, type.responds(to: make),
              let filter = type.perform(make, with: "gaussianBlur")?.takeUnretainedValue() as? NSObject
        else { return nil }
        filter.setValue("blur", forKey: "name")
        filter.setValue(0, forKey: "inputRadius")
        return filter
    }

    // MARK: Drawing

    private var isDark: Bool {
        liquid == nil || effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }

    private func updateColors() {
        let color = isDark ? NSColor.white : .black
        withoutAnimation {
            // Glass washes out the standard label color, which makes the level hard to see.
            bar.color(color.cgColor, scale: scale)
            cover.layer.borderColor = NSColor.white.withAlphaComponent(liquid == nil ? 0.14 : 0.3).cgColor
            draw(isOpening: true)
        }
    }

    private func drawSong(replacing old: Song?) {
        guard let song = state.song else { return }
        let contents = song.cover
        glow.layer.contents = song.glow
        guard let old else { return picture.contents = contents }
        let fade = CATransition()
        fade.duration = 0.4
        glow.layer.add(fade, forKey: "song")
        // The same song gets its cover late: only its name tells whether it is another one.
        guard let direction, old.title != song.title || old.artist != song.artist else {
            fade.duration = 0.25
            picture.add(fade, forKey: "song")
            picture.contents = contents
            return
        }
        let push = CATransition()
        push.type = .push
        push.subtype = direction == .next ? .fromRight : .fromLeft
        push.duration = 0.38
        push.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.1, 1)
        picture.add(push, forKey: "song")
        picture.contents = contents
    }

    /// Draws the symbols and texts that have changed.
    private func draw(isOpening: Bool) {
        for (element, symbol) in [(icon, layout.icon), (arrow, layout.arrow)] {
            guard let symbol else { continue }
            draw(element, [symbol.name, symbol.amount, symbol.size], isOpening: true) {
                Picture.symbol(symbol.name, symbol.amount, size: symbol.size, color: $0, scale: $1)
            }
        }
        for (element, line) in [(title, layout.title), (artist, layout.artist), (value, layout.value)] {
            guard let line else { continue }
            // In a different width, it is still the same text.
            let isSame = (element.text == line.text.string)
            element.text = line.text.string
            draw(element, [line.text, line.frame.width], isOpening: isOpening || isEarly || isSame || element === value) {
                Picture.text(line.text, size: line.frame.size, color: $0, scale: $1)
            }
        }
    }

    private func draw(
        _ element: Element, _ contents: [AnyHashable], isOpening: Bool, _ make: (NSColor, CGFloat) -> CGImage?
    ) {
        let drawn = AnyHashable(contents + [isDark, scale])
        guard element.drawn != drawn else { return }
        element.drawn = drawn
        if element.isShown, !isOpening {
            let fade = CATransition()
            fade.duration = 0.2
            element.layer.add(fade, forKey: "text")
        }
        element.layer.contents = make(isDark ? .white : .black, scale)
    }

    /// On whole pixels, so that it is sharp.
    private func frame(of element: Element, _ symbol: PopupLayout.Symbol) -> CGRect? {
        guard let contents = element.layer.contents else { return nil }
        let image = contents as! CGImage
        let size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        return CGRect(
            x: ((symbol.center.x - size.width / 2) * scale).rounded() / scale,
            y: ((symbol.center.y - size.height / 2) * scale).rounded() / scale, width: size.width, height: size.height)
    }
}

/// Symbols and text as pictures for layers, in a single color.
@MainActor
private enum Picture {
    static func symbol(_ name: String, _ amount: Double, size: CGFloat, color: NSColor, scale: CGFloat) -> CGImage? {
        let look = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
        guard let image = NSImage(systemSymbolName: name, variableValue: amount, accessibilityDescription: nil)?
            .withSymbolConfiguration(look) else { return nil }
        return draw(image.size, color, scale) { image.draw(in: $0) }
    }

    static func text(_ text: NSAttributedString, size: CGSize, color: NSColor, scale: CGFloat) -> CGImage? {
        draw(size, color, scale) { text.draw(with: $0, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]) }
    }

    private static func draw(
        _ size: CGSize, _ color: NSColor, _ scale: CGFloat, _ contents: (CGRect) -> Void
    ) -> CGImage? {
        let width = Int((size.width * scale).rounded(.up)), height = Int((size.height * scale).rounded(.up))
        guard width > 0, height > 0, let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        let old = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer { NSGraphicsContext.current = old }
        contents(CGRect(origin: .zero, size: size))
        // Keeps how strong each part is, like the waves of the speaker that aren't lit.
        color.setFill()
        CGRect(x: 0, y: 0, width: CGFloat(width) / scale, height: CGFloat(height) / scale).fill(using: .sourceIn)
        return context.makeImage()
    }
}
