import AppKit
import MagicPadCore
import SwiftUI

/// A small sign on the corner of Switch Apps in the Settings window: macOS doesn't allow its windows yet. A click on it opens
/// `PermissionBubble`.
struct PermissionBadge: View {
    @ObservedObject var look: Live<ControlItem.Look>
    @ObservedObject var badge: Live<WindowsBadge?>
    @ObservedObject var phase: Live<TurnButton.Phase>
    let size: CGSize

    private static let side: CGFloat = 22
    /// From the corner of the plate to its middle.
    private static let inset = CGSize(width: 7, height: 5)

    /// On the other side than the switch for the direction. On a narrow plate, that needs all of the upper edge.
    private static func isBelow(on plate: CGSize) -> Bool { plate.width < 76 }

    static func frame(on plate: CGRect) -> CGRect {
        CGRect(
            x: plate.minX + inset.width - side / 2,
            y: isBelow(on: plate.size) ? plate.maxY - inset.height - side / 2 : plate.minY + inset.height - side / 2,
            width: side, height: side)
    }

    private var isShown: Bool { badge.value != nil && !look.value.isLifted && look.value.tile == nil }

    var body: some View {
        let isBelow = Self.isBelow(on: look.value.frame(in: size, scale: 1).size)
        BadgeFace(badge: badge.value ?? .windows, phase: phase)
            .frame(width: Self.side, height: Self.side)
            .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
            .scaleEffect(isShown ? 1 : 0.4)
            .opacity(isShown ? 1 : 0)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isShown)
            .offset(
                x: Self.inset.width - Self.side / 2,
                y: isBelow ? Self.side / 2 - Self.inset.height : Self.inset.height - Self.side / 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isBelow ? .bottomLeading : .topLeading)
            .placed(look.value, in: size, scale: 1)
    }
}

/// The sign itself. The bubble draws it once more on top of its glass, at the same place. So it isn't of glass, which would look
/// different there.
private struct BadgeFace: View {
    var badge: WindowsBadge
    @ObservedObject var phase: Live<TurnButton.Phase>
    @Environment(\.colorScheme) private var colorScheme

    private var color: Color {
        let isDark = colorScheme == .dark
        guard badge.isUrgent else { return Color(white: isDark ? 0.4 : 0.94) }
        return isDark ? Color(red: 0.99, green: 0.74, blue: 0.33) : .orange
    }

    var body: some View {
        Image(systemName: badge.isUrgent ? "exclamationmark" : "info")
            .font(.system(size: 12, weight: .heavy))
            // White on orange is hard to read.
            .foregroundStyle(badge.isUrgent || colorScheme == .light ? .black.opacity(0.8) : Color.white)
            .frame(width: 22, height: 22)
            .background(Circle().fill(color))
            .overlay(GlassRim(shape: Circle(), strength: 1.4))
            .brightness(phase.value == .pointed ? 0.08 : 0)
            .scaleEffect(phase.value == .pressed ? 0.88 : phase.value == .pointed ? 1.1 : 1)
            .animation(.easeOut(duration: 0.12), value: phase.value)
    }
}

/// Says what the badge means, and leads on to `PermissionGuide`. A click anywhere else closes it.
@MainActor
final class PermissionBubble {
    private static let escKey: UInt16 = 53

    private var panel: NSPanel?
    private var drop: BadgeDrop?
    private var monitors: [Any] = []
    var isOpen: Bool { panel != nil }

    /// `place` is where the badge is on the screen.
    func show(
        _ badge: WindowsBadge, at place: NSRect, over window: NSWindow, phase: Live<TurnButton.Phase>, allow: @escaping () -> Void
    ) {
        close()
        let drop = BadgeDrop(badge, phase: phase, at: place, in: (window.screen ?? NSScreen.main)?.visibleFrame ?? .infinite)
        drop.allow = { [weak self] in
            self?.close()
            allow()
        }
        drop.close = { [weak self] in self?.close() }
        // Clicks go through where nothing is drawn, as long as nobody sets `ignoresMouseEvents`.
        let panel = GlassPanel(
            contentRect: drop.place, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.contentView = drop
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = NSWindow.Level(window.level.rawValue + 1)
        drop.open()
        panel.orderFrontRegardless()
        self.panel = panel
        self.drop = drop
        #if DEV_BUILD
        // Tells tests where its card is, from the top left of the screen.
        let card = drop.card.offsetBy(dx: drop.place.minX, dy: drop.place.minY)
        print("bubble \(card.minX) \((NSScreen.screens.first?.frame.maxY ?? 0) - card.maxY) \(card.width) \(card.height)")
        #endif
        watch()
    }

    /// It flows back into the badge.
    func close() {
        guard let panel, let drop else { return }
        self.panel = nil
        self.drop = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        drop.flowBack { panel.orderOut(nil) }
    }

    private func watch() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in MainActor.assumeIsolated { self?.close() } },
            NSEvent.addLocalMonitorForEvents(matching: clicks.union(.keyDown)) { [weak self] event in
                let isEsc = event.type == .keyDown && event.keyCode == Self.escKey, isClick = event.type != .keyDown
                let point = NSEvent.mouseLocation
                MainActor.assumeIsolated {
                    guard let self, let drop = self.drop else { return }
                    if isEsc || isClick && !drop.covers(point) { self.close() }
                }
                return isEsc ? nil : event
            },
        ].compactMap { $0 }
    }
}

/// A drop of glass that is pulled out of the badge and becomes a card with text. The badge stays in the same piece of glass, and
/// a neck between the two shows where it came from. At first the drop is as orange as the badge, and near it some of that stays.
private final class BadgeDrop: NSView {
    private static let ring = 15.0, gap = 17.0, lead: CGFloat = 46, margin: CGFloat = 40
    private static let drop = 26.0, radius = 22.0

    /// Where it is on the screen, with room to swing.
    let place: NSRect
    /// Where the card is in here once it is open.
    let card: CGRect
    var allow: () -> Void = {}
    var close: () -> Void = {}

    /// The middle of the badge.
    private let spot: CGPoint
    /// 1 if the card is above the badge, and -1 below it.
    private let way: Double
    private let isUrgent: Bool
    private let glass = LiquidBody(.ground)
    /// The color of the badge: all over the drop, and as light that comes from it.
    private let flood = CAShapeLayer(), light = CAGradientLayer(), lightMask = CAShapeLayer()
    private let front = NSView(), frontMask = CAShapeLayer()

    private var isOpen = false
    private var time = 0.0
    private var finish: () -> Void = {}
    /// How far the card has gone from the badge, how large it is, and how much glass there is around the badge.
    private var rise = Follower(stiffness: 250, damping: 22), size = Follower(stiffness: 230, damping: 21)
    private var hold = Follower(stiffness: 420, damping: 30)
    private lazy var ticker = Ticker(for: self) { [weak self] in self?.step(by: $0) ?? false }

    init(_ badge: WindowsBadge, phase: Live<TurnButton.Phase>, at place: NSRect, in screen: NSRect) {
        let text = NSHostingView(rootView: BubbleText(badge: badge, allow: {}))
        let size = text.fittingSize, reach = Self.ring + Self.gap + size.height, margin = Self.margin
        // Above the badge, so that its control can still be seen.
        way = place.midY + reach + 8 <= screen.maxY ? 1 : -1
        // As far to the left as it has to be to fit on the screen, but always with the badge below it.
        let over = place.midX - Self.lead + size.width + 8 - screen.maxX
        let lead = min(Self.lead + max(over, 0), size.width - Self.lead)
        spot = CGPoint(x: margin + lead, y: way > 0 ? margin : margin + reach)
        card = CGRect(x: margin, y: way > 0 ? margin + Self.ring + Self.gap : margin, width: size.width, height: size.height)
        self.place = NSRect(
            x: place.midX - spot.x, y: place.midY - spot.y, width: size.width + 2 * margin, height: reach + 2 * margin)
        isUrgent = badge.isUrgent
        super.init(frame: CGRect(origin: .zero, size: self.place.size))

        let colors = NSView(), sign = NSHostingView(rootView: BadgeFace(badge: badge, phase: phase).frame(width: 30, height: 30))
        for view in [glass, colors, front] {
            view.frame = bounds
            view.wantsLayer = true
            addSubview(view)
        }
        sign.sizingOptions = []
        sign.frame = CGRect(x: spot.x - 15, y: spot.y - 15, width: 30, height: 30)
        addSubview(sign)
        text.rootView = BubbleText(badge: badge) { [weak self] in self?.allow() }
        text.sizingOptions = []
        text.frame = card
        front.addSubview(text)
        front.layer?.mask = frontMask

        light.type = .radial
        light.locations = [0, 0.4, 1]
        light.startPoint = CGPoint(x: 0.5, y: 0.5)
        light.endPoint = CGPoint(x: 1, y: 1)
        light.frame = CGRect(x: spot.x - 130, y: spot.y - 130, width: 260, height: 260)
        let lit = CALayer()
        for layer in [lit, flood, lightMask] { layer.frame = bounds }
        lit.mask = lightMask
        lit.addSublayer(light)
        colors.layer?.addSublayer(lit)
        colors.layer?.addSublayer(flood)
        updateColors()
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        withoutAnimation { updateColors() }
    }

    private func updateColors() {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        glass.isDark = isDark
        // The gray badge has no color to give away.
        let color = isUrgent ? NSColor.systemOrange : NSColor(white: isDark ? 0.4 : 0.94, alpha: 1)
        flood.fillColor = color.cgColor
        light.colors = (isUrgent ? [0.5, 0.2, 0] : [0, 0, 0]).map { color.withAlphaComponent($0).cgColor }
    }

    // MARK: Pointer

    private var isOnBadge: (CGPoint) -> Bool { { [spot] in hypot($0.x - spot.x, $0.y - spot.y) <= Self.ring } }

    /// Whether a point on the screen is on it.
    func covers(_ point: NSPoint) -> Bool {
        let point = CGPoint(x: point.x - place.minX, y: point.y - place.minY)
        return isOnBadge(point) || glass.outline?.contains(point) == true
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let point = convert(point, from: superview)
        // The badge is below it now, so this takes its clicks.
        if isOnBadge(point) { return self }
        return card.contains(point) ? super.hitTest(convert(point, to: superview)) : nil
    }
    override func mouseDown(with event: NSEvent) {
        if isOnBadge(convert(event.locationInWindow, from: nil)) { close() }
    }

    // MARK: Moving

    func open() {
        isOpen = true
        time = 0
        hold.goal = 1
        rise.goal = 1
        step(by: 0)
        ticker.start()
    }

    func flowBack(_ finish: @escaping () -> Void) {
        isOpen = false
        time = 0
        size.goal = 0
        self.finish = finish
        ticker.start()
    }

    /// Returns whether anything still has to move.
    @discardableResult
    private func step(by new: Double) -> Bool {
        time += new
        // It leaves the badge first and then gets large, and the other way round on its way back.
        if isOpen {
            if time > 0.07 { size.goal = 1 }
        } else {
            if time > 0.08 { rise.goal = 0 }
            if time > 0.2 { hold.goal = 0 }
        }
        rise.step(by: new)
        size.step(by: new)
        hold.step(by: new)
        withoutAnimation { draw() }
        if !isOpen, time > 0.2, rise.value < 0.02, size.value < 0.02, hold.value < 0.05 {
            finish()
            return false
        }
        return rise.isMoving || size.isMoving || hold.isMoving || time < 0.25
    }

    private func draw() {
        let large = max(size.value, 0), far = max(rise.value, 0)
        let width = mix(Self.drop, card.width, large), height = mix(Self.drop, card.height, large)
        // The end of the card that is near the badge.
        let foot = mix(spot.y - way * Self.drop / 2, spot.y + way * (Self.ring + Self.gap), far)
        let box = LiquidBox(
            x: mix(spot.x, card.midX, large), y: foot + way * height / 2, width: width, height: height,
            radius: mix(Self.drop / 2, Self.radius, large))
        let ring = Self.ring * mix(0.7, 1, hold.value), end = foot + way * 8
        let neck = LiquidBox(
            x: spot.x, y: (spot.y + end) / 2, width: mix(22, 13, min(far, 1)), height: max(abs(end - spot.y), 1), radius: 3)
        glass.flow(around: [box, LiquidBox(x: spot.x, y: spot.y, width: ring * 2, height: ring * 2, radius: ring), neck])
        lightMask.path = glass.outline
        flood.path = glass.outline
        flood.opacity = Float(0.9 * (1 - ramp(large, from: 0.05, to: 0.75)))
        // The text comes last, when there is room for it.
        front.layer?.opacity = Float(ramp(large, from: 0.86, to: 1))
        frontMask.path = CGPath(
            roundedRect: CGRect(x: box.x - width / 2, y: box.y - height / 2, width: width, height: height),
            cornerWidth: box.radius, cornerHeight: box.radius, transform: nil)
    }

    private func mix(_ a: Double, _ b: Double, _ share: Double) -> Double { a + (b - a) * share }
    private func ramp(_ value: Double, from start: Double, to end: Double) -> Double {
        let share = min(max((value - start) / (end - start), 0), 1)
        return share * share * (3 - 2 * share)
    }
}

private struct BubbleText: View {
    let badge: WindowsBadge
    let allow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(badge.title).font(.headline)
                Text(badge.detail(needsOverride: Permission.needsOverride))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer(minLength: 0)
                Button("Turn On…", action: allow).buttonStyle(BubbleButton(isProminent: true))
            }
        }
        .padding(16)
        .fixedSize()
    }
}
