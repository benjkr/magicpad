import AppKit
import MagicPadCore
import SwiftUI

// What the switches in the settings do, played over and over. Nothing here is a drawing of the app: the trackpad, the slider and
// the popup of Switch Apps are the real ones, only smaller, and `ControlBoard` decides what the finger does, as always. So
// whatever changes there also changes here. Only the finger, the desktop and the windows are made up.

enum DemoLayout {
    static let size = CGSize(width: 420, height: 300)
}

/// A finger that isn't there. It goes on until what it does has happened, and not to a certain place, so that it also gets there if
/// the way is longer or shorter one day.
@MainActor
private final class DemoFinger {
    enum Move {
        case wait(Double)
        case touch(x: Double, y: Double)
        /// So many trackpads a second to the right and up.
        case slide(x: Double, y: Double, until: @MainActor () -> Bool)
        case lift
        /// Lets go of the key.
        case end
    }

    let pad: TrackpadModel
    let beat = DemoBeat()
    private(set) var board: ControlBoard
    private(set) var place: CGPoint?
    private var slide: SlideTracker.Slide?
    private var moves: [Move] = []
    private var next = 0
    private var speed = CGVector.zero
    private var clock = 0.0, since = 0.0
    /// The longest slide, in seconds, should what it waits for never happen.
    private static let patience = 2.5

    init(_ control: Control) {
        pad = TrackpadModel(controls: [control])
        pad.beat = beat
        board = ControlBoard([control])
    }

    /// From the start, with nothing open.
    func play(_ moves: [Move], jumpsToFinger: Bool = false) {
        self.moves = moves
        next = 0
        since = clock
        place = nil
        _ = board.cancel()
        board.jumpsToFinger = jumpsToFinger
    }

    /// The same as `SlideTracker` does with a real one.
    func step(by seconds: Double, level: Double = 0, count: Int = 0, parts: (Int) -> Parts = { _ in .none }) -> GestureEvent? {
        clock += seconds
        let isHeld = move(by: seconds)
        let touches = place.map { [Touch(id: 1, x: $0.x, y: $0.y)] } ?? []
        let event = board.update(touches: touches, triggerHeld: isHeld, time: clock, begin: { _ in level }, count: { count }, parts: parts)
        // Most of the time, it only rests.
        if touches != pad.touches.value { pad.setTouches(touches) }
        let new = board.kind.flatMap { kind in board.touchID.map { SlideTracker.Slide(kind: kind, touchID: $0, progress: board.progress) } }
        if new != slide {
            slide = new
            pad.setSlide(new)
        }
        return event?.gesture
    }

    /// Returns whether the key is held.
    private func move(by seconds: Double) -> Bool {
        guard moves.indices.contains(next) else { return true }
        var wanted = CGVector.zero, isDone = true, isHeld = true
        switch moves[next] {
        case .wait(let time): isDone = clock - since >= time
        case .touch(let x, let y): (place, speed) = (CGPoint(x: x, y: y), .zero)
        case .slide(let x, let y, let hasArrived):
            isDone = hasArrived() || clock - since > Self.patience
            if !isDone { wanted = CGVector(dx: x, dy: y) }
        case .lift: place = nil
        case .end: isHeld = false
        }
        // It speeds up and slows down like a real one.
        let share = 1 - exp(-seconds * 14)
        speed.dx += (wanted.dx - speed.dx) * share
        speed.dy += (wanted.dy - speed.dy) * share
        // Otherwise it never quite stops, and everything is drawn again and again for less than can be seen.
        if wanted == .zero, hypot(speed.dx, speed.dy) < 0.004 { speed = .zero }
        if let old = place {
            place = CGPoint(x: min(max(old.x + speed.dx * seconds, 0.03), 0.97), y: min(max(old.y + speed.dy * seconds, 0.03), 0.97))
        }
        if isDone { (next, since) = ((next + 1) % moves.count, clock) }
        return isHeld
    }
}

/// When SwiftUI may draw a demo. Its springs would otherwise go on for every picture on the screen, also between those of the clock.
@MainActor
final class DemoBeat {
    /// SwiftUI draws while AppKit lays it out. In between two beats, that waits.
    final class View<Content: SwiftUI.View>: NSHostingView<Content>, Beating {
        weak var beat: DemoBeat? { didSet { beat?.views.add(self) } }
        private var isDue = true

        override func layout() {
            if let beat, beat.isOn, !isDue { return beat.waiting.add(self) }
            isDue = false
            super.layout()
        }

        func beatCame() { isDue = true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    private var isOn = false
    private let views = NSHashTable<NSView>.weakObjects(), waiting = NSHashTable<NSView>.weakObjects()

    fileprivate func come() {
        isOn = true
        for view in views.allObjects { (view as? Beating)?.beatCame() }
        goOn()
    }

    /// The clock stands still. Nothing has to wait for it.
    fileprivate func stop() {
        isOn = false
        goOn()
    }

    private func goOn() {
        waiting.allObjects.forEach { $0.needsLayout = true }
        waiting.removeAllObjects()
    }
}

@MainActor
private protocol Beating { func beatCame() }

@MainActor
protocol Demo {
    var beat: DemoBeat { get }
    /// Gets the seconds since the last time.
    func step(by seconds: Double)
    /// For people who don't want things to move: this many seconds pass at once, and then it stays like that.
    var still: Double { get }
}

/// Plays all demos while they can be seen. There is one clock for everything that moves in them, with at most 60 pictures a second: macOS draws
/// the glass again for each, and two clocks could take turns and add up to 120.
struct DemoClock: NSViewRepresentable {
    let demos: [Demo]

    func makeNSView(context: Context) -> ClockView { ClockView(demos) }
    func updateNSView(_ view: ClockView, context: Context) {}

    final class ClockView: NSView {
        private let demos: [Demo]
        private lazy var ticker = Ticker(for: self, rate: 60) { [weak self] seconds in
            guard let self else { return false }
            guard let window, window.isVisible, window.occlusionState.contains(.visible) else {
                demos.forEach { $0.beat.stop() }
                return false
            }
            for demo in demos {
                demo.step(by: seconds)
                demo.beat.come()
            }
            return true
        }

        init(_ demos: [Demo]) {
            self.demos = demos
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            ticker.stop()
            demos.forEach { $0.beat.stop() }
            guard let window else { return }
            // It stops when the window closes, and goes on when that is there again.
            NotificationCenter.default.addObserver(self, selector: #selector(start), name: NSWindow.didBecomeKeyNotification, object: window)
            // The same while other windows cover it, or it is in another space.
            NotificationCenter.default.addObserver(self, selector: #selector(goOn), name: NSWindow.didChangeOcclusionStateNotification, object: window)
            start()
        }

        @objc private func goOn() {
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { ticker.start() }
        }

        @objc private func start() {
            guard NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return ticker.start() }
            // Once they are there.
            DispatchQueue.main.async { [demos] in
                MainActor.assumeIsolated {
                    for demo in demos { for _ in 0..<Int(demo.still * 30) { demo.step(by: 1.0 / 30) } }
                }
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// Something colorful for the glass to lie on.
struct DemoDesktop: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        // Each by itself: half transparent, as one picture they would have other colors.
        ZStack {
            LinearGradient(
                colors: isDark
                    ? [Color(red: 0.07, green: 0.13, blue: 0.36), Color(red: 0.3, green: 0.16, blue: 0.48)]
                    : [Color(red: 0.55, green: 0.75, blue: 0.98), Color(red: 0.83, green: 0.72, blue: 0.97)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
                .drawnOnce()
            RadialGradient(colors: [Color(red: 0.98, green: 0.45, blue: 0.5).opacity(0.75), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 260).drawnOnce()
            RadialGradient(colors: [Color(red: 0.2, green: 0.72, blue: 0.9).opacity(0.6), .clear], center: UnitPoint(x: 0.1, y: 0.15), startRadius: 0, endRadius: 230).drawnOnce()
        }
    }
}

/// A small trackpad with a finger on it, as in Practice.
private struct DemoPad: View {
    let model: TrackpadModel
    let size: CGSize
    let scale: CGFloat

    var body: some View {
        // For the shadow of a control at the edge.
        let edge = 40 * scale
        Apart(content: DemoScene(model: model, size: size, scale: scale).padding(edge), beat: model.beat)
            .padding(-edge)
            .frame(width: size.width, height: size.height)
    }
}

private struct DemoScene: View {
    @ObservedObject var model: TrackpadModel
    let size: CGSize
    let scale: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            TrackpadPicture(model: model, isInWindow: true, size: size, scale: scale)
            ForEach(model.items) { item in
                PlateSymbol(item: item, look: item.look, size: size, scale: scale, isWhite: colorScheme == .dark)
            }
            Fingers(model: model, size: size, scale: scale)
        }
        .frame(width: size.width, height: size.height)
    }
}

/// Draws something that always moves apart from the rest of the window. Otherwise SwiftUI goes over the whole window for each of its pictures.
private struct Apart<Content: View>: NSViewRepresentable {
    let content: Content
    let beat: DemoBeat?

    func makeNSView(context: Context) -> NSHostingView<Content> {
        let view = DemoBeat.View(rootView: content)
        view.beat = beat
        view.sizingOptions = []
        return view
    }
    func updateNSView(_ view: NSHostingView<Content>, context: Context) { view.rootView = content }
    /// Otherwise AppKit measures it again each time.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSHostingView<Content>, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions() }
}

// MARK: Jump to Finger Position

/// A finger touches the volume away from where it is, twice.
@MainActor
final class JumpDemo: Demo {
    let still = 2.4
    private let finger = DemoFinger(Control(.volume, area: PadArea(left: 0, right: 1, bottom: 0.3, top: 0.7)))
    fileprivate var pad: TrackpadModel { finger.pad }
    var beat: DemoBeat { finger.beat }
    fileprivate var jumps: Bool? {
        didSet { if jumps != oldValue { play() } }
    }
    private var level = 0.3

    private func play() {
        let finger = finger, x = { finger.place?.x ?? 0 }
        finger.play([
            .wait(0.7), .touch(x: 0.68, y: 0.5), .wait(0.8), .slide(x: 0.24, y: 0) { x() >= 0.84 }, .wait(0.6), .lift,
            // Takes the level back to about where it was.
            .wait(0.8), .touch(x: 0.5, y: 0.5), .wait(0.8), .slide(x: -0.24, y: 0) { x() <= 0.34 }, .wait(0.6), .lift, .wait(0.5), .end,
        ], jumpsToFinger: jumps == true)
    }

    func step(by seconds: Double) {
        if case .changed(let new) = finger.step(by: seconds, level: level) { level = new }
        pad.items.first?.latestLevel.set(level)
    }
}

struct JumpPicture: View {
    let demo: JumpDemo
    let jumps: Bool

    var body: some View {
        demo.jumps = jumps
        return DemoPad(model: demo.pad, size: CGSize(width: 344, height: 215), scale: 1)
    }
}

// MARK: Show Windows in Switch Apps

/// A finger goes through a row of apps, and down to the windows of one of them if they are shown.
@MainActor
final class WindowsDemo: Demo {
    let still = 4.5
    private let finger = DemoFinger(Control(.apps, area: PadArea(left: 0.06, right: 0.94, bottom: 0.14, top: 0.86)))
    fileprivate var pad: TrackpadModel { finger.pad }
    var beat: DemoBeat { finger.beat }
    fileprivate var showsWindows: Bool? {
        didSet { if showsWindows != oldValue { play() } }
    }
    private weak var row: AppRowContent?
    private static let names = ["Safari", "Mail", "Notes", "Music", "Photos"]
    private static let chosen = 2
    /// More would not fit below the app in this small picture.
    private static let titles = ["Garden Plan", "Trip to Rome"]
    private static let windows = titles.enumerated().map { AppWindows.Window.drawn(UInt32.max - 1 - UInt32($0), $1) }
    private lazy var icons = Self.names.map { name -> CGImage? in
        let path = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.\(name)")?.path ?? "/System/Applications/\(name).app"
        var frame = CGRect(x: 0, y: 0, width: 128, height: 128)
        return NSWorkspace.shared.icon(forFile: path).cgImage(forProposedRect: &frame, context: nil, hints: nil)
    }
    private lazy var pictures = Self.titles.enumerated().map { DrawnWindow.picture($1, $0) }

    private func play() {
        let finger = finger
        func app(_ index: Int) -> @MainActor () -> Bool { { (finger.board.reach?.choice.index ?? 0) == index } }
        func window(_ index: Int) -> @MainActor () -> Bool { { finger.board.partReach?.choice.index == index } }
        let last = Self.windows.count - 1
        finger.play([.wait(0.6), .touch(x: 0.3, y: 0.64), .wait(0.6)] + (showsWindows == true ? [
            .slide(x: 0.2, y: 0, until: app(Self.chosen)), .wait(0.6), .slide(x: 0, y: -0.18) { finger.board.partReach != nil }, .wait(0.5),
            .slide(x: 0.16, y: 0, until: window(last)), .wait(1), .slide(x: 0, y: 0.18) { finger.board.partReach == nil }, .wait(0.4),
            .slide(x: -0.2, y: 0, until: app(0)),
        ] : [
            .slide(x: 0.2, y: 0, until: app(Self.names.count - 2)), .wait(0.6), .slide(x: -0.2, y: 0, until: app(1)), .wait(0.6),
            .slide(x: -0.2, y: 0, until: app(0)),
        ]) + [.wait(0.5), .lift, .wait(0.7), .end])
    }

    fileprivate func draw(in row: AppRowContent) {
        self.row = row
        row.isDriven = true
        row.draw(icons, names: Self.names)
        row.show(Reach(choice: Choice(index: 0, count: Self.names.count), position: 0.5), nil, nil, isNew: true)
        row.letGo()
        play()
    }

    func step(by seconds: Double) {
        guard let row else { return }
        defer { row.drive(by: seconds) }
        let count = Self.names.count, shows = showsWindows == true
        _ = finger.step(by: seconds, count: count) { shows && $0 == Self.chosen ? Parts(count: Self.windows.count, first: 0) : .none }
        guard let reach = finger.board.reach ?? finger.board.rest(count: count) else { return row.letGo() }
        let index = reach.choice.index, hasWindows = shows && index == Self.chosen
        row.show(
            reach, hasWindows ? .init(app: pid_t(index), all: Self.windows, icon: icons[index]) : nil, finger.board.partReach, isNew: false)
        if hasWindows { for (window, picture) in zip(Self.windows, pictures) { picture.map { row.show($0, of: window.id, once: true) } } }
    }
}

struct WindowsPicture: View {
    let demo: WindowsDemo
    let showsWindows: Bool

    var body: some View {
        demo.showsWindows = showsWindows
        return VStack(spacing: 0) {
            SmallRow(demo: demo).frame(height: 206)
            DemoPad(model: demo.pad, size: CGSize(width: 136, height: 78), scale: 0.4)
            Spacer(minLength: 0)
        }
    }
}

/// The popup of Switch Apps, smaller.
private struct SmallRow: NSViewRepresentable {
    let demo: WindowsDemo

    func makeNSView(context: Context) -> SmallRowView { SmallRowView(demo) }
    func updateNSView(_ view: SmallRowView, context: Context) {}

    final class SmallRowView: NSView {
        private let demo: WindowsDemo
        private let row = AppRowContent()

        init(_ demo: WindowsDemo) {
            self.demo = demo
            super.init(frame: .zero)
            wantsLayer = true
            addSubview(row)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { row.stop() }
        }

        override func layout() {
            super.layout()
            guard bounds.height > 0 else { return }
            let scale = bounds.height / AppRowContent.height
            let size = CGSize(width: bounds.width / scale, height: AppRowContent.height)
            withoutAnimation { layer?.sublayerTransform = CATransform3DMakeScale(scale, scale, 1) }
            guard row.frame.size != size else { return }
            row.frame = CGRect(origin: .zero, size: size)
            demo.draw(in: row)
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// What is in the windows of a demo.
enum DrawnWindow {
    /// A small document with a title and lines of text.
    static func picture(_ title: String, _ look: Int) -> CGImage? {
        let papers: [(paper: NSColor, ink: NSColor)] = [
            (NSColor(red: 0.96, green: 0.84, blue: 0.66, alpha: 1), NSColor(red: 0.78, green: 0.33, blue: 0.24, alpha: 1)),
            (NSColor(red: 0.81, green: 0.93, blue: 0.87, alpha: 1), NSColor(red: 0.18, green: 0.49, blue: 0.36, alpha: 1)),
            (NSColor(red: 0.85, green: 0.86, blue: 0.98, alpha: 1), NSColor(red: 0.29, green: 0.27, blue: 0.68, alpha: 1)),
        ]
        let (paper, ink) = papers[look % papers.count], size = CGSize(width: 320, height: 210)
        guard let image = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 320, pixelsHigh: 210, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
        paper.setFill()
        CGRect(origin: .zero, size: size).fill()
        NSColor(white: 0.93, alpha: 1).setFill()
        CGRect(x: 0, y: 186, width: 320, height: 24).fill()
        for (index, color) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
            color.setFill()
            NSBezierPath(ovalIn: CGRect(x: 9 + index * 16, y: 193, width: 10, height: 10)).fill()
        }
        (title as NSString).draw(at: CGPoint(x: 18, y: 138), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 30), .foregroundColor: ink])
        NSColor(white: 0.25, alpha: 0.45).setFill()
        for line in 0..<5 { CGRect(x: 18, y: 114 - line * 20, width: [270, 250, 280, 230, 120][(line + look) % 5], height: 7).fill() }
        NSGraphicsContext.restoreGraphicsState()
        return image.cgImage
    }
}
