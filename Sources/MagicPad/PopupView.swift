import AppKit
import MagicPadCore

/// Everything on the popup: the cover, symbols, text and the bar. These are only layers, which Core Animation moves.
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
        let layer = CALayer(), edge: CALayer
        /// Text, symbols and the bar.
        let inside = CALayer()

        init(_ place: CGRect, edge: CALayer) {
            self.edge = edge
            for layer in [layer, inside] {
                layer.anchorPoint = .zero
                layer.bounds = place
                layer.position = place.origin
            }
            layer.mask = edge
            layer.addSublayer(inside)
        }

    }

    private let notch: CGSize
    private let black: NotchBody?
    /// Instead of it where there is no notch.
    private let melting: MeltingBody?

    /// Holds everything, and fades as a whole.
    private let stage = CALayer()
    private let main: Contents

    private let bar = LevelBar()
    private let glow = Element(), cover = Element(), icon = Element()
    private let sprint: Sprint, arrow: Element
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

    init(notch: Notch, size: CGSize) {
        self.notch = notch.size
        var closed = PopupLayout()
        closed.body = notch.closed
        closed.radius = 9
        self.closed = closed
        black = notch.isReal ? NotchBody(notch: notch.size) : nil
        melting = !notch.isReal ? MeltingBody() : nil
        level = Element(bar.layer)
        sprint = Sprint()
        arrow = Element(sprint)
        // The layouts are measured from the middle of the upper edge.
        let place = CGRect(origin: CGPoint(x: -size.width / 2, y: 0), size: size)
        main = Contents(place, edge: melting?.mask ?? CALayer())
        if melting == nil { main.edge.backgroundColor = .black }
        super.init(frame: CGRect(origin: .zero, size: size))
        let host = CALayer()
        layer = host
        wantsLayer = true

        host.addSublayer(stage)
        stage.bounds = place
        stage.anchorPoint = CGPoint(x: 0.5, y: 0)
        stage.position = CGPoint(x: size.width / 2, y: 0)
        stage.opacity = 0
        if let back = black?.back ?? melting?.back { stage.addSublayer(back) }
        stage.addSublayer(main.layer)
        if let black {
            stage.addSublayer(black.rim)
            main.edge.cornerCurve = .continuous
            main.edge.anchorPoint = CGPoint(x: 0.5, y: 0)
            main.edge.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        }

        if let melting { stage.addSublayer(melting.rim) }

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
    }

    required init?(coder: NSCoder) { nil }

    /// So that y goes down in the layers too.
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateColors()
    }

    /// Everything that comes and goes.
    private var elements: [Element] { [glow, cover, level, icon, arrow, title, artist, value] }

    // MARK: Showing something

    func show(_ new: PopupState, isSkip: Bool = false) {
        let old = state, isOpening = !isOpen
        let next = PopupLayout.of(new, notch: notch)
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
                    isOpening || isEarly ? .open : Self.motion(to: new.status),
                    isOpening: isOpening)
            } else {
                draw(isOpening: false)
            }
            if isSkip, case .skip(let skip) = new.status { sprint.run(skip, after: isOpening ? 0.07 : 0) }
        }
    }

    /// Goes back to where it came from. Until that is over, it can turn around at any time.
    func hide() {
        guard isOpen else { return }
        isOpen = false
        withoutAnimation {
            if let melting { melt(melting) }
            guard let black else { return }
            if let place = layout.bar { bar.show(barSymbol, at: start(of: place), animated: true) }
            layout = closed
            black.move(to: layout.body, radius: layout.radius, with: .close)
            main.edge.move(to: NotchBody.reaching(layout.body), radius: layout.radius, with: .close)
            for element in elements where element.isShown {
                if element !== level, element !== glow {
                    let place = start(of: element.layer.frame, isText: keepsSize(element))
                    element.layer.move(to: place, with: .close)
                    if element === cover { fitPicture(place.size, .close) }
                }
                hide(element, for: element === cover ? 0.2 : 0.1)
            }
            stage.fade(to: 0, for: 0.08, after: 0.34)
        }
    }

    /// Without a notch, it becomes a drop with the cover in it, and then the edge takes that in.
    private func melt(_ body: MeltingBody) {
        let now = CACurrentMediaTime(), closing = Melting.closing(at: now)
        body.move(to: .gone, closing)
        if let place = layout.bar { bar.show(barSymbol, at: melted(place, y: place.bar.minY * 0.64), animated: true, with: closing) }
        for element in elements where element.isShown {
            element.isShown = false
            if element !== level {
                let place = melted(element, element.layer.frame)
                // The cover is in the middle of the drop before the others are.
                element.layer.move(
                    to: place, radius: element === cover ? coverRadius(place.width) : nil, element === glow ? closing.straightDown : closing,
                    sliding: element === cover ? Motion(response: 0.25, damping: 1) : nil)
                if element === cover { fitPicture(place.size, closing.across, closing.acrossStart) }
            }
            if element === cover {
                element.layer.fade(to: 0, for: 0.12, after: 0.14)
            } else {
                element.layer.fade(to: 0, for: element === glow ? 0.4 : isText(element) ? 0.1 : 0.14, element === glow ? .easeIn : .easeOut)
            }
        }
        layout = closed
        stage.fade(to: 0, for: 0.08, after: 0.36)
    }

    /// Hidden behind the notch, or where that would be.
    private let closed: PopupLayout

    private static func motion(to status: PopupState.Status) -> Motion {
        if case .level = status { return .unfold }
        return .fold
    }

    // MARK: Moving

    private func arrange(_ motion: Motion?, isOpening: Bool) {
        if isOpening {
            stage.fade(to: 1, for: 0)
        }
        let now = CACurrentMediaTime()
        if isOpening { melting?.move(to: HangingShape(closed), .opening(at: now)) }
        melting?.move(to: HangingShape(layout), motion.map { .together($0, at: now) })
        black?.move(to: layout.body, radius: layout.radius, with: motion)
        if black != nil { main.edge.move(to: NotchBody.reaching(layout.body), radius: layout.radius, with: motion) }

        let delay = motion == nil ? 0 : isOpening ? 0.05 : 0.06
        // The cover comes out of the notch first, right where the text is then.
        let textDelay = isEarly ? 0.12 : delay
        // Wide enough for when the body goes a little too far.
        place(glow, at: layout.glows ? layout.body.insetBy(dx: melting == nil ? 0 : -14, dy: 0) : nil, motion, after: 0, isOpening)
        place(cover, at: layout.cover.map(paused), motion, after: 0, isOpening)
        place(icon, at: layout.icon.flatMap { frame(of: icon, $0) }, motion, after: delay, isOpening)
        place(arrow, at: layout.arrow.flatMap { frame(of: arrow, $0) }, motion, after: delay, isOpening)
        place(title, at: layout.title?.frame, motion, after: textDelay, isOpening)
        place(artist, at: layout.artist?.frame, motion, after: textDelay, isOpening)
        place(value, at: layout.value?.frame, motion, after: delay, isOpening)

        if let place = layout.bar {
            let isHidden = !level.isShown && (level.layer.presentation()?.opacity ?? 0) < 0.03
            if isHidden, isEarly { bar.show(barSymbol, at: melting == nil ? start(of: place) : melted(place, y: start(of: place).bar.minY + 15), animated: false) }
            if melting != nil, isOpening || isHidden && isEarly {
                bar.show(barSymbol, at: start(of: place), animated: true, with: .opening(at: openedAt))
            }
            bar.show(
                barSymbol, at: place, animated: motion != nil && (!isHidden || isEarly),
                with: isEarly && melting != nil ? motion.map { .together($0, at: isOpening || isHidden ? openedAt : now) } : nil)
        }
        place(level, at: layout.bar == nil ? nil : .zero, motion, after: 0, isOpening)
    }

    private func place(
        _ element: Element, at frame: CGRect?, _ motion: Motion?, after delay: Double, _ isOpening: Bool
    ) {
        guard let frame else { return hide(element, for: motion == nil ? 0 : 0.1) }
        let layer = element.layer, isCover = element === cover
        let radius = isCover ? coverRadius(frame.width) : nil
        // What arrives a little later comes out with the rest.
        var isMelting = melting != nil && isOpening
        if !element.isShown {
            // Unless it is still on its way back.
            if (layer.presentation()?.opacity ?? 0) < 0.03 || motion == nil {
                let start = element === level ? frame
                    : melting != nil && isEarly ? melted(element, frame)
                    : element === glow ? frame
                    : isEarly ? start(of: frame, isText: keepsSize(element))
                    : frame.offsetBy(dx: 0, dy: -5)
                layer.move(to: start, radius: isCover ? coverRadius(start.width) : nil, with: nil)
                if isCover { fitPicture(start.size, nil) }
                if melting != nil, isEarly { isMelting = true }
            }
            layer.fade(to: 1, for: motion == nil ? 0 : isCover ? 0.12 : 0.16, after: delay)
        }
        element.isShown = true
        if isMelting {
            // To where it would come out of a notch, and from there on just like it does there.
            let opening = Melting.opening(at: openedAt), start = element === glow
                ? CGRect(x: frame.minX, y: 0, width: frame.width, height: closed.body.height) : start(of: frame, isText: keepsSize(element))
            layer.move(to: start, radius: isCover ? coverRadius(start.width) : nil, element === glow ? opening.straightDown : opening)
            layer.move(to: frame, radius: radius, with: motion, since: openedAt)
            if isCover {
                fitPicture(start.size, opening.across, openedAt)
                fitPicture(frame.size, motion, openedAt)
            }
            return
        }
        // Text moves, but it is never stretched.
        if keepsSize(element) { layer.bounds.size = frame.size }
        layer.move(to: frame, radius: radius, with: motion)
        if isCover { fitPicture(frame.size, motion) }
    }

    private func hide(_ element: Element, for duration: Double) {
        guard element.isShown else { return }
        element.isShown = false
        element.layer.fade(to: 0, for: duration)
    }

    private func isText(_ element: Element) -> Bool { element === title || element === artist || element === value }
    /// The arrows run by themselves, and are never stretched either.
    private func keepsSize(_ element: Element) -> Bool { isText(element) || element === arrow }

    private func coverRadius(_ side: CGFloat) -> CGFloat {
        (side * 0.24).rounded()
    }

    private func fitPicture(_ size: CGSize, _ motion: Motion?, _ start: Double? = nil) {
        picture.move(to: CGRect(origin: .zero, size: size), with: motion, since: start)
    }

    /// Where something comes from: the notch.
    private func start(of frame: CGRect, isText: Bool) -> CGRect {
        if isText { return frame.offsetBy(dx: 0, dy: -12) }
        let inside = max(notch.width / 2 - 20, 0), size = CGSize(width: frame.width * 0.5, height: frame.height * 0.5)
        return CGRect(
            x: min(max(frame.midX, -inside), inside) - size.width / 2,
            y: min(frame.midY, notch.height / 2) - size.height / 2, width: size.width, height: size.height)
    }

    /// Where something is in the drop that a popup becomes without a notch: the cover in its middle, and the rest folded up.
    private func melted(_ element: Element, _ frame: CGRect) -> CGRect {
        if element === glow { return CGRect(x: frame.minX, y: -6, width: frame.width, height: 4) }
        if element === cover { return CGRect(x: -11, y: -12, width: 22, height: 22) }
        if element === arrow { return CGRect(x: frame.midX * 0.08 - frame.width / 2, y: -frame.height / 2, width: frame.width, height: frame.height) }
        let size = CGSize(width: frame.width * 0.4, height: frame.height * 0.4)
        // Next to the cover, and not on it.
        let isNextToCover = layout.cover != nil && (element === title || element === artist)
        return CGRect(
            x: isNextToCover ? 44 : frame.midX * 0.08 - size.width / 2, y: element === artist ? 2 : -6, width: size.width, height: size.height)
    }

    private func melted(_ place: LevelBar.Place, y: CGFloat) -> LevelBar.Place {
        LevelBar.Place(
            bar: CGRect(x: -16, y: y, width: 32, height: place.bar.height * 0.6),
            symbol: CGPoint(x: 0, y: place.symbol.y * 0.5), scale: place.scale * 0.4)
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
        isPaused ? frame.insetBy(dx: frame.width * 0.06, dy: frame.height * 0.06) : frame
    }

    // MARK: Drawing

    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }

    private func updateColors() {
        withoutAnimation {
            bar.color(.white, scale: scale)
            cover.layer.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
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
        if let symbol = layout.arrow { sprint.fit(symbol.size, scale: scale) }
        if let symbol = layout.icon {
            draw(icon, [symbol.name, symbol.amount, symbol.size], isOpening: true) {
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
        let drawn = AnyHashable(contents + [scale])
        guard element.drawn != drawn else { return }
        element.drawn = drawn
        if element.isShown, !isOpening {
            let fade = CATransition()
            fade.duration = 0.2
            element.layer.add(fade, forKey: "text")
        }
        element.layer.contents = make(.white, scale)
    }

    /// On whole pixels, so that it is sharp.
    private func frame(of element: Element, _ symbol: PopupLayout.Symbol) -> CGRect? {
        if element === arrow {
            return CGRect(
                x: symbol.center.x - Sprint.room.width / 2, y: symbol.center.y - Sprint.room.height / 2,
                width: Sprint.room.width, height: Sprint.room.height)
        }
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
enum Picture {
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

private extension HangingShape {
    init(_ layout: PopupLayout) {
        self.init(half: layout.body.width / 2, height: layout.body.maxY, radius: layout.radius, flare: 8)
    }
}
