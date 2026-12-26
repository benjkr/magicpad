import AppKit
import MagicPadCore

/// What is in the popup of the queue. x is measured from the middle of the notch, and y goes down from the top.
///
/// Everything here follows springs that are stepped for every picture on the screen, because the rows, the glass around them and the
/// finger all pull at each other. Only layers move. Texts are drawn once, and only for the rows that can be seen.
@MainActor
final class QueueView: NSView {
    /// One song. It goes from its row up to the card when it is chosen.
    @MainActor
    private final class Row {
        let song: SongList.Song
        let cover = CALayer(), title = CALayer(), artist = CALayer()
        /// Which place in the queue it is at.
        var place = Follower(stiffness: 380, damping: 33)
        /// 1 when it is on the card.
        var head = Follower(stiffness: 250, damping: 26)
        var alpha = Follower(stiffness: 420, damping: 41)
        /// 1 when it was thrown away.
        var gone = Follower(stiffness: 260, damping: 30)
        var isThrown = false
        /// What its texts were drawn for.
        var drawn: [AnyHashable] = []
        var hasCover = false
        var layers: [CALayer] { [cover, title, artist] }

        init(_ song: SongList.Song) {
            self.song = song
            cover.masksToBounds = true
            cover.cornerCurve = .continuous
            cover.minificationFilter = .trilinear
            cover.contentsGravity = .resizeAspectFill
            cover.borderWidth = 0.5
            cover.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
            title.minificationFilter = .trilinear
            for text in [title, artist] { text.anchorPoint = .zero }
        }
    }
    private final class Flipped: NSView { override var isFlipped: Bool { true } }

    // MARK: Sizes

    /// Rows are low, and the one at the finger is higher.
    private static let small = 33.0, big = 62.0
    /// Space for this much of the list.
    private static let most = 264.0
    private static let shift = 26.0
    private static let titleSize = 15.0, headScale = 13.0 / 15

    let notch: Notch
    /// Of the card. The same as in the popup for the volume, see `PopupLayout`.
    private let side: Double, half: Double, height: Double
    private var coverPlace: CGPoint { CGPoint(x: -half + 14 + side / 2, y: 14 + side / 2) }
    private var headText: CGPoint { CGPoint(x: -notch.size.width / 2 + 2, y: notch.size.height + 4) }
    /// Where the list starts, how much of it can be seen, and where the drawer ends.
    private var top: Double { height + 7 }
    private var room: Double { min(Self.most, Double(max(order.count - 1, 1)) * Self.small + 60) }
    private var full: Double { top + room + 4 }

    // MARK: Layers

    private let ground = LiquidBody(.ground), dropGlass = LiquidBody(.drop), front = Flipped()
    private let stage = CALayer(), card = CALayer(), clip = CALayer(), glow = CALayer(), bars = CALayer()
    private let body: NotchBody, melting: MeltingBody?
    private let red = CALayer(), number = CALayer(), remove = CALayer()
    private var numberText = ""
    private lazy var ticker = Ticker(for: self) { [weak self] in self?.step(by: $0) ?? false }

    // MARK: State

    private(set) var isOpen = false
    private var isPlaying = false
    private var rows: [String: Row] = [:]
    /// As it was when the finger came down, and as it is shown.
    private var list = SongList([])
    private var order: [SongList.Song] = []
    private var choice = 0
    private var isPressed = false, isHeld = false
    private var time = 0.0, heldAt = 0.0
    /// The card. It is as wide and high as the notch when it is closed.
    private var wide = Follower(stiffness: 300, damping: 27), tall = Follower(stiffness: 260, damping: 25)
    /// The drawer, the light around the chosen one, and how far it was taken out or pushed out.
    private var open = Follower(stiffness: 230, damping: 24), lit = Follower(stiffness: 420, damping: 41)
    private var out = Follower(stiffness: 420, damping: 27), pull = Follower(stiffness: 500, damping: 40)
    /// Where the rows are large, and how far the list is scrolled.
    private var focus = Follower(stiffness: 640, damping: 46), scroll = Follower(stiffness: 300, damping: 32)
    private var drop = StickyDrop(size: 47)
    private var closesCardAt: Double?
    /// Without a notch, the card moves as if there was one, and this makes a drop of it: how much of the notch's width and
    /// height is gone. See `Melting`.
    private var thin = Follower(stiffness: 322, damping: 35.9), low = Follower(stiffness: 2742, damping: 104.7)
    private var leavesAt: Double?
    private var cardWidth: Double { wide.value - (closed.width - 2 * HangingShape.gone.half) * thin.value }
    private var cardHeight: Double { tall.value - (closed.height - HangingShape.gone.height) * low.value }
    /// The latest songs whose covers were asked for.
    private var asked: [String] = []

    init(notch: Notch) {
        self.notch = notch
        side = notch.size.height + 24
        half = notch.size.width / 2 + side + 28
        height = side + 28
        body = NotchBody(notch: notch.size)
        melting = notch.isReal ? nil : MeltingBody()
        super.init(frame: CGRect(x: 0, y: 0, width: 2 * half + 160, height: height + Self.most + 70))
        wantsLayer = true
        let host = CALayer()
        front.layer = host
        for view in [ground, dropGlass, front] as [NSView] {
            view.frame = bounds
            view.wantsLayer = true
            addSubview(view)
        }
        host.addSublayer(stage)
        stage.position = CGPoint(x: bounds.midX, y: 0)
        for layer in [melting?.back ?? body.back, clip, melting?.rim ?? body.rim] { card.addSublayer(layer) }
        clip.mask = melting?.mask
        clip.anchorPoint = CGPoint(x: 0.5, y: 0)
        clip.masksToBounds = notch.isReal
        clip.cornerCurve = .continuous
        clip.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        clip.addSublayer(glow)
        card.zPosition = 2
        bars.zPosition = 3
        red.zPosition = 1.2
        red.backgroundColor = NSColor.systemRed.cgColor
        red.cornerCurve = .continuous
        for layer in [number, remove] { layer.zPosition = 1.6 }
        for _ in 0..<4 {
            let bar = CALayer()
            bar.backgroundColor = .white
            bar.cornerRadius = 1.25
            bars.addSublayer(bar)
        }
        for layer in [card, bars, red, number, remove] { stage.addSublayer(layer) }
        wide.snap(to: closed.width)
        tall.snap(to: closed.height)
        if !notch.isReal { [\QueueView.thin, \.low].forEach { self[keyPath: $0].snap(to: 1) } }
        updateColors()
    }

    required init?(coder: NSCoder) { nil }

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

    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }
    /// How wide it is and where it ends when it can't be seen.
    private var closed: (width: Double, height: Double) {
        (notch.closed.width, notch.closed.maxY)
    }
    /// Without a notch: how far the drop has opened into a card.
    private var spread: Double { notch.isReal ? 1 : (cardWidth - 2 * HangingShape.gone.half) / (2 * (half - HangingShape.gone.half)) }
    /// Everything folds up in the middle of the drop.
    private func onCard(_ place: CGPoint) -> CGPoint {
        notch.isReal ? place : CGPoint(x: place.x * spread, y: mix(cardHeight / 2, place.y + cardHeight - height, spread))
    }

    private func updateColors() {
        ground.isDark = isDark
        dropGlass.isDark = isDark
        numberText = ""
        withoutAnimation {
            let text = Self.line("Remove", 12, .semibold), size = CGSize(width: 80, height: 16)
            remove.contents = Picture.text(text, size: size, color: .white, scale: scale)
            remove.bounds.size = size
        }
    }

    /// Another spring that goes on from where this one is.
    private static func follower(_ stiffness: Double, _ damping: Double, from old: Follower) -> Follower {
        var new = Follower(stiffness: stiffness, damping: damping)
        new.snap(to: old.value)
        return new
    }

    // MARK: The finger

    func open(_ list: SongList, isPlaying: Bool) {
        self.list = list
        self.isPlaying = isPlaying
        order = list.songs
        (choice, isPressed, isHeld, closesCardAt) = (0, true, false, nil)
        withoutAnimation {
            for row in rows.values { row.layers.forEach { $0.removeFromSuperlayer() } }
            rows = [:]
            glow.contents = order.first.flatMap { SongCovers.shared.cover(of: $0.uri)?.glow }
        }
        for path in [\QueueView.lit, \.out, \.pull, \.scroll] { self[keyPath: path].snap(to: 0) }
        if !notch.isReal {
            (thin, low) = (Self.follower(322, 35.9, from: thin), Self.follower(2742, 104.7, from: low))
            tall = Self.follower(260, 25, from: tall)
            (thin.goal, low.goal, leavesAt) = (0, 0, nil)
        }
        focus.snap(to: 0.6)
        drop = StickyDrop(size: 47)
        (wide.goal, tall.goal, open.goal) = (2 * half, height, 1)
        isOpen = true
        step(by: 0)
        ticker.start()
    }

    func show(_ place: ListPlace) {
        guard isOpen, isPressed, place.count == list.songs.count else { return }
        choice = place.index
        var share = 0.0
        switch place.hold {
        case .nothing: order = list.songs
        case .moving(let from):
            if !isHeld { (isHeld, heldAt) = (true, time) }
            // The others make room.
            order = from == place.index ? list.songs : list.after(.move(from: from, to: place.index)).songs
        case .removing(let part): share = part
        case .done: order = list.songs
        }
        arrange()
        lit.goal = choice == 0 || place.hold == .done ? 0 : 1
        out.goal = isHeld ? 1 : 0
        pull.goal = share
        // Grows and shrinks with the finger, but holds on to the nearest one.
        let lean = isHeld || share > 0 ? 0 : min(max(place.position - Double(choice), -0.5), 0.5) * 0.35
        focus.goal = max(Double(choice) + lean, 0.6)
    }

    /// The finger lifted and changed something, but the queue stays open.
    func did(_ action: ListAction) {
        guard isOpen, isPressed else { return }
        if case .remove(let index) = action, order.indices.contains(index) { throwAway(index) }
        list = list.after(action)
        order = list.songs
        isHeld = false
        choice = min(choice, order.count - 1)
        lit.goal = 0
        out.goal = 0
        pull.goal = 0
        arrange()
    }

    private func throwAway(_ index: Int) {
        let thrown = row(of: order[index], at: index)
        thrown.isThrown = true
        thrown.gone.goal = 1
        thrown.alpha.goal = 0
    }

    func finish(_ action: ListAction?) {
        guard isOpen, isPressed else { return }
        isPressed = false
        out.goal = 0
        pull.goal = 0
        switch action {
        case .choose(let index)? where order.indices.contains(index) && index > 0:
            // The others stay in the drawer while it closes.
            let chosen = row(of: order[index], at: index)
            rows[order[0].id]?.alpha.goal = 0
            order = list.after(.choose(index)).songs
            choice = 0
            chosen.head.goal = 1
            lit.goal = 0
            open.goal = 0
            isPlaying = true
            withoutAnimation { draw(chosen) }
            showGlow()
        case .remove(let index)? where order.indices.contains(index) && index > 0:
            throwAway(index)
            order.remove(at: index)
            choice = 0
            lit.goal = 0
            arrange()
        case .move?: focus.goal = Double(choice)
        default:
            // Nothing happened, or what was taken out goes back.
            order = list.songs
            arrange()
            if !isHeld { lit.goal = 0 }
        }
    }

    /// Back into the notch. Until that is over, it can open again.
    func close() {
        guard isOpen else { return }
        isOpen = false
        isPressed = false
        // First the drawer goes in, if it is still out.
        closesCardAt = time + (open.value > 0.5 ? 0.2 : 0)
        open.goal = 0
        lit.goal = 0
        out.goal = 0
        pull.goal = 0
    }

    func stop() {
        ticker.stop()
        withoutAnimation { for row in rows.values { row.layers.forEach { $0.removeFromSuperlayer() } } }
        rows = [:]
        asked = []
        leavesAt = nil
        if !notch.isReal { [\QueueView.thin, \.low].forEach { self[keyPath: $0].snap(to: 1) } }
        for path in [\QueueView.open, \.lit] { self[keyPath: path].snap(to: 0) }
        wide.snap(to: closed.width)
        tall.snap(to: closed.height)
        isOpen = false
    }

    // MARK: Rows

    private func arrange() {
        for (place, song) in order.enumerated() where place > 0 { rows[song.id]?.place.goal = Double(place) }
    }

    /// Only those that can be seen are there.
    @discardableResult
    private func row(of song: SongList.Song, at place: Int) -> Row {
        if let row = rows[song.id] { return row }
        let row = Row(song)
        row.place.snap(to: Double(max(place, 1)))
        row.head.snap(to: place == 0 ? 1 : 0)
        row.alpha.snap(to: 1)
        rows[song.id] = row
        withoutAnimation {
            row.layers.forEach(stage.addSublayer)
            draw(row)
        }
        return row
    }

    func show(coverOf uri: String) {
        for row in rows.values where row.song.uri == uri && !row.hasCover {
            let fade = CATransition()
            fade.duration = 0.2
            row.cover.add(fade, forKey: "cover")
            withoutAnimation { draw(row) }
        }
        if order.first?.uri == uri { showGlow() }
    }

    private func showGlow() {
        let fade = CATransition()
        fade.duration = 0.35
        glow.add(fade, forKey: "glow")
        withoutAnimation { glow.contents = order.first.flatMap { SongCovers.shared.cover(of: $0.uri)?.glow } }
    }

    private static func line(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight, _ strength: CGFloat = 1, _ side: NSTextAlignment = .center) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = side
        style.lineBreakMode = .byTruncatingTail
        return NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor.white.withAlphaComponent(strength),
            .paragraphStyle: style,
        ])
    }

    /// Its texts and its cover, if they aren't up to date. Only call this without animations.
    private func draw(_ row: Row) {
        if !row.hasCover {
            let cover = SongCovers.shared.cover(of: row.song.uri)?.image
            row.hasCover = cover != nil
            row.cover.contents = cover ?? Self.placeholder
        }
        let isHead = row.head.goal == 1, isChosen = !isHead && choice > 0 && order.indices.contains(choice) && order[choice].id == row.song.id
        // Next to the chosen one is its place in the queue.
        let width: CGFloat = isHead ? (notch.size.width + 16) / Self.headScale : isChosen ? (isHeld ? 172 : 206) : 300
        let ink: NSColor = isHead || isDark ? .white : .black
        let new: [AnyHashable] = [width, ink, scale]
        guard row.drawn != new else { return }
        row.drawn = new
        for (layer, text, size) in [
            (row.title, Self.line(row.song.title, Self.titleSize, .semibold, 1, .left), CGSize(width: width, height: 20)),
            (row.artist, Self.line(row.song.artist, 12, .regular, 0.7, .left), CGSize(width: min(width, 240), height: 16)),
        ] {
            layer.contents = Picture.text(text, size: size, color: ink, scale: scale)
            layer.bounds.size = size
        }
    }

    /// For songs without a cover, and until it is there.
    private static let placeholder: CGImage? = {
        let size = 96.0
        guard let context = CGContext(
            data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let note = Picture.symbol("music.note", 1, size: 44, color: NSColor(white: 1, alpha: 0.6), scale: 1) else { return nil }
        context.setFillColor(CGColor(gray: 0.36, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        context.draw(note, in: CGRect(
            x: (size - Double(note.width)) / 2, y: (size - Double(note.height)) / 2, width: Double(note.width), height: Double(note.height)))
        return context.makeImage()
    }()

    // MARK: Moving

    private func mix(_ a: Double, _ b: Double, _ share: Double) -> Double { a + (b - a) * share }
    private func clamp(_ value: Double) -> Double { min(max(value, 0), 1) }

    /// Where the middle of a place in the list is, if those near the finger take more room.
    private func lens(_ place: Double) -> Double {
        let more = (Self.big - Self.small) * min(max(lit.value, 0), 1.1) * Double.pi.squareRoot() / 2
        return Self.small * (place - 0.5) + more * (erf(place - focus.value) - erf(0.5 - focus.value))
    }

    /// How large the row at a place is. 1 is at the finger.
    private func growth(_ place: Double) -> Double { exp(-(place - focus.value) * (place - focus.value)) * clamp(lit.value) }

    /// Returns whether it is still there.
    @discardableResult
    private func step(by passed: Double) -> Bool {
        time += passed
        if let end = closesCardAt, time >= end {
            closesCardAt = nil
            wide.goal = closed.width
            if notch.isReal {
                tall.goal = closed.height
            } else {
                // It draws in from both sides first.
                thin = Self.follower(386, 39.3, from: thin)
                thin.goal = 1
                leavesAt = time + 0.04
            }
            if notch.isReal, let song = order.first { rows[song.id]?.alpha.goal = 0 }
        }
        if let start = leavesAt, time >= start {
            (tall, low) = (Self.follower(469, 43.3, from: tall), Self.follower(469, 43.3, from: low))
            (tall.goal, low.goal, leavesAt) = (closed.height, 1, nil)
        }
        for path in [\QueueView.wide, \.tall, \.thin, \.low, \.open, \.lit, \.out, \.pull, \.focus] { self[keyPath: path].step(by: passed) }
        let width = clamp((wide.value - closed.width) / (2 * half - closed.width))
        // The drawer waits until the card is large enough to hide it.
        let slid = open.value * clamp((width - 0.55) / 0.4) * (notch.isReal ? 1 : clamp((spread - 0.6) / 0.3))
        let bottom = mix(mix(16, height - 28, width), full, slid), above = full - bottom
        followFinger(passed)
        withoutAnimation {
            fill(above: above)
            for (id, row) in rows {
                for path in [\Row.place, \.head, \.alpha, \.gone] { row[keyPath: path].step(by: passed) }
                if row.alpha.value < 0.01, row.alpha.goal == 0 {
                    row.layers.forEach { $0.removeFromSuperlayer() }
                    rows[id] = nil
                }
            }
            moveRows(slid: slid, bottom: bottom, above: above)
            moveGlass(slid: slid, bottom: bottom, above: above, by: passed)
            moveCard(width)
        }
        return isOpen || closesCardAt != nil || leavesAt != nil || wide.isMoving || tall.isMoving || thin.isMoving || low.isMoving
    }

    /// The list only scrolls when the finger would leave what can be seen.
    private func followFinger(_ passed: Double) {
        if isPressed || isHeld {
            let y = lens(Double(max(choice, 1))), end = lens(Double(order.count) - 0.5)
            scroll.goal = max(min(max(scroll.goal, y - room + 74), y - 34, end - room + 10), 0)
        }
        scroll.step(by: passed)
    }

    /// Makes the rows that come into view, and takes away those that are far off.
    private func fill(above: Double) {
        guard !order.isEmpty else { return }
        row(of: order[0], at: 0)
        guard open.value > 0.01 || open.goal > 0 else { return }
        var seen: [Int] = []
        for place in 1..<max(order.count, 1) {
            let y = lens(Double(place)) - scroll.value
            if y > -60, y < room + 60 { seen.append(place) } else if y >= room + 60 { break }
        }
        guard let first = seen.first, let last = seen.last else { return }
        // While it closes, the one that was chosen isn't in the list any more.
        if open.goal > 0 { for place in seen { row(of: order[place], at: place) } }
        for (id, row) in rows where row.head.goal == 0 && !row.isThrown && !(isHeld && order[choice].id == id) {
            if row.place.value < Double(first) - 6 || row.place.value > Double(last) + 6 {
                row.layers.forEach { $0.removeFromSuperlayer() }
                rows[id] = nil
            }
        }
        // Those in sight first, and then a few more in both directions.
        let near = ([0] + seen + Array(last + 1..<last + 7) + Array(max(first - 4, 0)..<first)).filter(order.indices.contains)
        let songs = near.map { order[$0].uri }
        if songs != asked {
            asked = songs
            SongCovers.shared.want(songs)
        }
    }

    private struct Spot {
        var cover: CGPoint, side: Double, text: CGPoint, scale: Double, alpha: Double, titleAlpha: Double, artistAlpha: Double
    }

    /// How far to the side the chosen one is.
    private func aside(_ row: Row) -> Double {
        if row.isThrown { return -34 - 150 * row.gone.value }
        guard choice > 0, order.indices.contains(choice), order[choice].id == row.song.id else { return 0 }
        return out.value * Self.shift - pull.value * 34
    }

    private func spot(_ row: Row, slid: Double, bottom: Double, above: Double) -> Spot {
        // The one that flies up into the card doesn't go up with the drawer as well.
        let above = row.head.goal == 1 ? 0 : above
        let grown = row.isThrown ? 1 : growth(row.place.value), y = top + lens(row.place.value) - scroll.value - above
        let side = mix(25, 44, grown), left = -cardWidth / 2 + 23 + mix(5, 1, grown) + aside(row)
        let seen = clamp((bottom - y - 15) / 20) * clamp((y - height + 2) / 14) * clamp(slid * 5)
        return Spot(
            cover: CGPoint(x: left + side / 2, y: y), side: side,
            text: CGPoint(x: left + side + mix(10, 12, grown), y: y - mix(8.5, 19, grown)), scale: mix(0.85, 1, grown),
            alpha: row.isThrown ? clamp(1 - row.gone.value * 3) : seen, titleAlpha: mix(0.72, 1, grown), artistAlpha: clamp((grown - 0.45) / 0.4))
    }

    private var chosen: Row? { order.indices.contains(choice) ? rows[order[choice].id] : nil }

    private func moveRows(slid: Double, bottom: Double, above: Double) {
        let playing = order.first.flatMap { rows[$0.id] }
        // The one that is carried or flies up. Those that it passes make way, so that nothing shows through it.
        let moving = isHeld ? chosen : !isPressed && playing.map { $0.head.value < 0.97 } ?? false ? playing : nil
        var movingY = 0.0
        if let moving {
            let spot = spot(moving, slid: slid, bottom: bottom, above: above)
            movingY = mix(spot.cover.y, coverPlace.y, moving.head.value)
        }
        let cardShare = notch.isReal ? clamp((wide.value - 2 * half + 58) / 40) : clamp((spread - 0.5) / 0.35)
        var coverPlace = onCard(coverPlace), headText = onCard(headText)
        let whole = mix(0.4, 1, spread)
        if !notch.isReal {
            // The cover is in the middle of the drop before the others are, and they are next to it and not on it.
            coverPlace.x = self.coverPlace.x * pow(max(spread, 0), 1.3)
            headText.x = mix(20, self.headText.x, spread)
        }
        let side = mix(22, self.side, spread), coverShare = notch.isReal ? cardShare : clamp((cardHeight - 24) / 16)
        for row in rows.values {
            draw(row)
            let spot = spot(row, slid: slid, bottom: bottom, above: above), head = row.head.value
            let isFront = row === playing, isLeaving = head > 0.5 && !isFront
            let side = mix(spot.side, side, head), scale = mix(spot.scale, Self.headScale * whole, head)
            row.cover.bounds.size = CGSize(width: side, height: side)
            row.cover.position = CGPoint(x: mix(spot.cover.x, coverPlace.x, head), y: mix(spot.cover.y, coverPlace.y, head))
            row.cover.cornerRadius = side * 0.24
            let x = mix(spot.text.x, headText.x, head), y = mix(spot.text.y, headText.y, head)
            row.title.position = CGPoint(x: x, y: y)
            row.title.transform = CATransform3DMakeScale(scale, scale, 1)
            row.artist.position = CGPoint(x: x, y: y + 20 * scale)
            row.artist.transform = CATransform3DMakeScale(mix(1, whole, head), mix(1, whole, head), 1)
            var alpha = clamp(row.alpha.value)
            if isLeaving { alpha = pow(alpha, 6) }
            let isFolded = head > 0.5 && (isPressed || isLeaving || !isOpen)
            if let moving, row !== moving, head < 0.5 {
                alpha *= clamp((abs(spot.cover.y - movingY) - 18) / 24) * (isHeld ? mix(1, 0.6, clamp(out.value)) : 1)
            }
            let share = clamp(isFront ? head * 2 : head)
            for (layer, own) in [(row.cover, 1), (row.title, spot.titleAlpha), (row.artist, spot.artistAlpha)] {
                let alpha = !isFolded ? alpha : alpha * (layer === row.cover ? coverShare : cardShare)
                layer.opacity = Float(alpha * mix(spot.alpha * own, 1, share))
                layer.zPosition = isFront || head > 0.5 ? 3 : row === chosen || row.isThrown ? 1.5 : 1
            }
        }
    }

    private func moveGlass(slid: Double, bottom: Double, above: Double, by passed: Double) {
        let middle = bounds.midX, floor = bounds.height, thrown = rows.values.first { $0.isThrown }
        var place = CGPoint(x: 0, y: top + 5 - above)
        if let row = thrown ?? chosen, choice > 0 || !isPressed {
            let spot = spot(row, slid: slid, bottom: bottom, above: above)
            // The glass lets go of what is thrown away.
            place = CGPoint(x: thrown == nil ? aside(row) : -34 * pull.value, y: mix(spot.cover.y, coverPlace.y, row.head.value))
        }
        let out = clamp(out.value), away = max(out, clamp(pull.value))
        drop.step(by: passed, .init(
            thing: isHeld || thrown != nil ? 1000 : choice, place: .init(x: middle + place.x, y: floor - place.y), pull: .init(x: 0, y: 0), isPulled: isPressed))
        let width = 2 * half - 36, shape = drop.shape {
            LiquidBox(x: $0.x, y: $0.y, width: width + 8 * out, height: 55 + 3 * out, radius: 17)
        }
        var boxes = [LiquidBox(x: middle, y: floor - (40 + bottom) / 2, width: cardWidth - 24, height: bottom - 40, radius: 24)]
        // It gives where a song is taken out.
        if away > 0.02 { boxes.append(shape.grown(by: mix(-8, 6, away))) }
        ground.flow(around: boxes)
        ground.alphaValue = clamp((bottom - height + 24) / 20)
        dropGlass.flow(around: [shape])
        dropGlass.alphaValue = choice == 0 && isPressed || thrown != nil ? 0 : clamp(lit.value) * (isPressed || isHeld ? clamp(slid * 2 - 0.8) : 1)

        // Its place in the queue, on the right. It turns red on its way out.
        let y = floor - shape.y, isGoing = pull.goal > 0.35
        if choice > 0 {
            let text = isHeld ? "Plays " + Self.turn(choice) : Self.turn(choice)
            if text != numberText {
                numberText = text
                let size = CGSize(width: 90, height: 16)
                number.contents = Picture.text(Self.line(text, 12, .medium, 0.85, .right), size: size, color: isDark ? .white : .black, scale: scale)
                number.bounds.size = size
            }
        }
        let shown = choice > 0 && thrown == nil ? clamp(lit.value * 2 - 1) * clamp(slid * 3 - 2) : 0
        number.position = CGPoint(x: half - 76 + place.x, y: y)
        number.opacity = Float(shown * (isHeld ? clamp((time - heldAt) / 0.15) : isGoing ? 0 : 0.75))
        remove.position = CGPoint(x: half - 66 + place.x, y: y)
        remove.opacity = Float(isGoing ? shown : 0)
        let left = thrown.map { 1 - clamp($0.gone.value) } ?? 1
        var redPlace = CGPoint(x: place.x, y: y)
        if let thrown { redPlace = CGPoint(x: aside(thrown), y: spot(thrown, slid: slid, bottom: bottom, above: above).cover.y) }
        red.bounds.size = CGSize(width: width * left, height: 55 * left)
        red.position = redPlace
        red.cornerRadius = 17 * left
        red.opacity = Float(thrown != nil ? 0.8 * left * left : isPressed ? clamp(pull.value * 1.6 - 0.5) * 0.8 : 0)
    }

    private func moveCard(_ width: Double) {
        let share = clamp((wide.value - closed.width) / min(120, 2 * half - closed.width))
        let frame = CGRect(x: -cardWidth / 2, y: min(cardHeight, 0), width: cardWidth, height: max(cardHeight, 0)), radius = mix(9, 28, share)
        body.move(to: frame, radius: radius, with: nil)
        if let melting {
            let melt = 1 - clamp(spread), gone = HangingShape.gone
            melting.set(HangingShape(half: cardWidth / 2, height: cardHeight, radius: mix(28, gone.radius, melt), flare: mix(8, gone.flare, melt)))
            card.opacity = Float(clamp(cardHeight / 4))
        }
        clip.bounds = NotchBody.reaching(frame)
        clip.position = CGPoint(x: 0, y: clip.bounds.minY)
        clip.cornerRadius = radius
        glow.frame = frame
        glow.opacity = Float(notch.isReal ? share : 1)
        bars.position = onCard(CGPoint(x: half - 39, y: 14 + side / 2))
        bars.transform = CATransform3DMakeScale(mix(0.4, 1, spread), mix(0.4, 1, spread), 1)
        bars.opacity = Float(
            !notch.isReal ? clamp((spread - 0.5) / 0.35)
                : isOpen || closesCardAt != nil ? clamp((wide.value - 2 * half + 68) / 60) : 0)
        for (index, bar) in (bars.sublayers ?? []).enumerated() {
            let wave = sin(time * [7.1, 9.3, 6.2, 8.4][index] + Double(index) * 1.7), swing = 0.7 + 0.3 * sin(time * 3.1 + Double(index))
            let height = isPlaying ? 16 * (0.38 + 0.31 * (1 + wave) * swing) : 3
            bar.frame = CGRect(x: Double(index) * 5 - 8.75, y: -height / 2, width: 2.5, height: height)
        }
    }

    /// When a song plays, by its place in the queue.
    private static func turn(_ place: Int) -> String {
        let ending = (11...13).contains(place % 100) ? "th" : [1: "st", 2: "nd", 3: "rd"][place % 10] ?? "th"
        return place == 1 ? "next" : "\(place)\(ending)"
    }
}
