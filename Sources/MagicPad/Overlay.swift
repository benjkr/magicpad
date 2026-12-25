import AppKit
import MagicPadCore
import SwiftUI

/// The small glass popup in the top-right corner of the screen. macOS only shows its own for
/// the volume keys.
@MainActor
final class Overlay: NSObject {
    enum Content {
        case level(ControlKind, Double)
        /// Anything else that was done.
        case message(Readout)
        /// Something was just played or paused. `isPlaying` is nil when macOS doesn't tell which, and
        /// `volume` when the output has no volume control.
        case playback(isPlaying: Bool?, volume: Double?)
        case skip(Skip)
    }

    private let panel: NSPanel
    private let model = OverlayModel()
    /// Moved directly, because having SwiftUI go over the whole popup for every movement of the finger
    /// takes much longer.
    private let bar = VolumeBar()
    /// What the popup turns into, right after it appears.
    private var nextSymbol: PlaybackSymbol?

    override init() {
        let content = NSHostingView(rootView: OverlayView(model: model, bar: bar))
        panel = GlassPanel(
            contentRect: NSRect(origin: .zero, size: content.fittingSize),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        super.init()
        panel.contentView = content
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    }

    /// Draws the popup once without showing it, because the first time takes longest.
    func warmUp() {
        prepare()
        perform(#selector(close), with: nil, afterDelay: 0.5)
    }

    /// Gets the popup ready, still invisible, so that it can appear at once. `hide()` puts it away again.
    func prepare() {
        guard !panel.isVisible else { return }
        moveToCorner()
        panel.orderFrontRegardless()
    }

    func show(_ content: Content) {
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        // While the popup is invisible, everything goes straight to its place.
        let wasSkip = model.skip != nil
        model.isAnimated = model.isShown && !wasSkip
        nextSymbol = nil
        var skip: Skip?
        if case .skip(let direction) = content {
            skip = direction
            model.isAnimated = false
        }
        if model.skip != skip { model.skip = skip }
        var message: Readout?
        if case .message(let readout) = content { message = readout }
        let wasMessage = model.message != nil
        if model.message != message { model.message = message }
        if wasMessage { model.isAnimated = false }
        switch content {
        case .level(let kind, let level):
            showLevel(level, of: kind)
            showSymbol(nil)
        case .message:
            showSymbol(nil)
        case .playback(let isPlaying, let volume):
            if let volume { showLevel(volume, of: .volume) }
            let symbol = isPlaying.map { $0 ? PlaybackSymbol.play : .pause } ?? .either
            nextSymbol = symbol
            if model.isShown, !wasSkip, !wasMessage {
                showSymbol(symbol)
            } else {
                // Starts as the volume, or else as what it was, so that you see it change.
                showSymbol(volume == nil || wasSkip || wasMessage ? symbol.opposite : nil)
                perform(#selector(showNextSymbol), with: nil, afterDelay: 0.05)
            }
        case .skip:
            showSymbol(nil)
            model.skips += 1
        }
        if !panel.isVisible {
            moveToCorner()
            panel.orderFrontRegardless()
        }
        if !model.isShown { model.isShown = true }
    }

    private func showLevel(_ level: Double, of kind: ControlKind) {
        bar.level = level
        let symbol = kind.symbol(level: level)
        if model.levelSymbol != symbol.name { model.levelSymbol = symbol.name }
        if model.amount != symbol.amount { model.amount = symbol.amount }
    }

    private func showSymbol(_ symbol: PlaybackSymbol?) {
        bar.show(symbol, animated: model.isAnimated)
        if model.symbol != symbol { model.symbol = symbol }
    }

    @objc private func showNextSymbol() {
        model.isAnimated = true
        showSymbol(nextSymbol)
    }

    /// Lingers for a moment and fades out, like the Mac's own.
    func hide() {
        for step in [#selector(fadeOut), #selector(close)] {
            NSObject.cancelPreviousPerformRequests(withTarget: self, selector: step, object: nil)
        }
        // A symbol that changes needs a little longer to be read.
        perform(#selector(fadeOut), with: nil, afterDelay: nextSymbol == nil ? 0.7 : 1)
    }

    @objc private func fadeOut() {
        model.isShown = false
        perform(#selector(close), with: nil, afterDelay: 0.4)
    }

    @objc private func close() {
        panel.orderOut(nil)
    }

    private func moveToCorner() {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
        else { return }
        let visible = screen.visibleFrame
        let overhang = OverlayView.margin - 12
        panel.setFrameOrigin(NSPoint(
            x: visible.maxX - panel.frame.width + overhang,
            y: visible.maxY - panel.frame.height + overhang))
    }
}

@MainActor
private final class OverlayModel: ObservableObject {
    /// Says which level the bar shows.
    @Published var levelSymbol = "speaker.wave.3.fill"
    /// How much of that symbol is lit, like the waves of the speaker.
    @Published var amount = 0.0
    /// Shown instead of the bar.
    @Published var message: Readout?
    /// Only there after playing or pausing.
    @Published var symbol: PlaybackSymbol?
    /// Whether the next change is animated.
    var isAnimated = false
    /// Only there after changing songs.
    @Published var skip: Skip?
    /// Counts the skipped songs, so that every one of them shows when the popup is still there.
    @Published var skips = 0
    @Published var isShown = false
}

private enum PlaybackSymbol {
    case play, pause
    /// Both, for when macOS doesn't tell which.
    case either

    var opposite: Self {
        switch self {
        case .play: return .pause
        case .pause: return .play
        case .either: return .either
        }
    }
}

private struct OverlayView: View {
    /// Room around the glass for its shadow.
    static let margin: CGFloat = 28
    private static let symbolWidth: CGFloat = 76

    @ObservedObject var model: OverlayModel
    let bar: VolumeBar

    var body: some View {
        glass
            .opacity(model.isShown ? 1 : 0)
            .scaleEffect(model.isShown ? 1 : 0.94, anchor: .topTrailing)
            // Quick to appear, so that it feels connected to the finger.
            .animation(.easeOut(duration: model.isShown ? 0.1 : 0.25), value: model.isShown)
            // A fixed size, so the panel never has to resize.
            .frame(width: VolumeBar.popupSize.width, height: VolumeBar.popupSize.height, alignment: .trailing)
            .padding(Self.margin)
    }

    @ViewBuilder
    private var glass: some View {
        if let skip = model.skip {
            Image(systemName: skip == .next ? "forward.fill" : "backward.fill")
                .font(.system(size: 18, weight: .medium))
                .bounce(model.skips)
                .frame(width: Self.symbolWidth, height: VolumeBar.popupSize.height)
                .panelGlass(in: Capsule())
                .overlay(GlassRim(shape: Capsule()))
        } else if let message = model.message {
            Label(message.text, systemImage: message.symbol)
                .lineLimit(1)
                .padding(.horizontal, 20)
                .frame(height: VolumeBar.popupSize.height)
                .panelGlass(in: Capsule())
                .overlay(GlassRim(shape: Capsule()))
        } else {
            volume
        }
    }

    /// The volume, or another level. After playing or pausing, its bar folds up into the symbol, and the glass
    /// closes around that. Only the glass changes its size: what is in it stays in place.
    private var volume: some View {
        let isFolded = model.symbol != nil
        let width = isFolded ? Self.symbolWidth : VolumeBar.popupSize.width
        return Color.clear
            .frame(width: width)
            .panelGlass(in: Capsule())
            .overlay(GlassRim(shape: Capsule()))
            .frame(width: VolumeBar.popupSize.width, alignment: .trailing)
            .overlay {
                contents(isFolded: isFolded)
                    .mask(alignment: .trailing) { Capsule().frame(width: width) }
            }
            .animation(model.isAnimated ? Spring.to(isFolded: isFolded).animation : nil, value: isFolded)
    }

    private func contents(isFolded: Bool) -> some View {
        VolumeBarView(bar: bar)
            .overlay(alignment: .leading) {
                Image(systemName: model.levelSymbol, variableValue: model.amount)
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 26)
                    .padding(.leading, 17)
                    // Changes with the level at once, only its appearing takes time.
                    .transaction { $0.animation = nil }
                    .opacity(isFolded ? 0 : 1)
                    // Comes back once the glass has opened that far.
                    .animation(
                        model.isAnimated ? .easeOut(duration: 0.12).delay(isFolded ? 0 : 0.12) : nil, value: isFolded)
            }
            // Appearing is an animation too, but only of the popup as a whole.
            .transaction { if !model.isAnimated { $0.animation = nil } }
    }
}

private extension View {
    @ViewBuilder
    func bounce(_ count: Int) -> some View {
        if #available(macOS 14.0, *) {
            symbolEffect(.bounce, value: count)
        } else {
            self
        }
    }
}

private struct VolumeBarView: NSViewRepresentable {
    let bar: VolumeBar

    func makeNSView(context: Context) -> VolumeBar { bar }
    func updateNSView(_ view: VolumeBar, context: Context) {}
}

/// How the popup folds and unfolds. The glass is moved by SwiftUI and the bar by Core Animation. With
/// the same speed they stay together.
private struct Spring {
    var response: Double
    var damping: Double

    static func to(isFolded: Bool) -> Spring {
        isFolded ? Spring(response: 0.42, damping: 0.78) : Spring(response: 0.3, damping: 1)
    }

    var animation: Animation { .spring(response: response, dampingFraction: damping) }

    /// How far a spring without bounce has come, from 0 to 1. The thin bars of the pause symbol would
    /// disappear in a bounce.
    func progress(at time: Double) -> Double {
        let turns = max(0, time) * 2 * .pi / response
        return 1 - (1 + turns) * exp(-turns)
    }

    /// When it is as good as there.
    var duration: Double { response * 1.5 }
}

/// Three pieces with four corners, and a line around them that makes the corners round. Any of these
/// can turn into any other.
private struct Outline {
    var corners: [CGPoint]
    var line: Double

    func mixed(with other: Outline, _ share: Double) -> Outline {
        Outline(
            corners: zip(corners, other.corners).map { a, b in
                CGPoint(x: a.x + (b.x - a.x) * share, y: a.y + (b.y - a.y) * share)
            },
            line: line + (other.line - line) * share)
    }

    var path: CGPath {
        let path = CGMutablePath()
        for start in stride(from: 0, to: corners.count, by: 4) {
            path.addLines(between: Array(corners[start..<start + 4]))
            path.closeSubpath()
        }
        return path
    }
}

/// The bar that shows the level, and folds up into a play or pause symbol. It is as large as the whole
/// popup, and only changes layers. Core Animation does the movement.
///
/// What folds up is the whole length of the bar, not the part that is filled. That is always as long
/// and ends where the symbol is, so it looks the same at every volume, and the level can follow
/// the finger from the start.
private final class VolumeBar: NSView {
    static let popupSize = CGSize(width: 280, height: 48)
    private static let place = CGRect(x: 55, y: 21, width: 208, height: 6)
    private static let symbolCenter = CGPoint(x: 242, y: 24)
    /// The symbol is only bright while it is small, so that it never looks like a full bar.
    private static let foldFade = 0.3
    private static let unfoldFade = 0.12
    /// Gives the glass a head start, so that it never cuts off the bar.
    private static let unfoldDelay = 0.035
    /// The level waits until the bar has reached it.
    private static let fillDelay = 0.19

    var level = 0.0 {
        didSet { if level != oldValue { moveFill() } }
    }

    private var symbol: PlaybackSymbol?
    /// The latest movement, or nil after a change without one.
    private var movement: (from: Outline, start: Double)?
    /// The whole length of the bar, or the symbol.
    private let shape = CAShapeLayer()
    private let fill = CALayer()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        shape.lineJoin = .round
        fill.anchorPoint = .zero
        fill.position = Self.place.origin
        layer?.addSublayer(shape)
        layer?.addSublayer(fill)
        moveFill()
        show(nil, animated: false, force: true)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateColors()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateColors()
    }

    private func updateColors() {
        // Glass washes out the standard label color, which makes the level hard to see.
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let color = isDark ? NSColor.white.cgColor : NSColor.black.cgColor
        withoutAnimation {
            // Otherwise the symbol is blurry on Retina screens.
            shape.contentsScale = window?.backingScaleFactor ?? 2
            shape.fillColor = color
            shape.strokeColor = color
            fill.backgroundColor = color
        }
    }

    private func moveFill() {
        withoutAnimation {
            fill.bounds.size = CGSize(width: Self.place.width * level, height: Self.place.height)
            fill.cornerRadius = min(fill.bounds.width, fill.bounds.height) / 2
        }
    }

    /// Turns into the symbol, or back into the bar if it is nil.
    func show(_ symbol: PlaybackSymbol?, animated: Bool, force: Bool = false) {
        guard symbol != self.symbol || force else { return }
        let old = animated ? outline(at: CACurrentMediaTime()) : nil
        self.symbol = symbol
        movement = old.map { ($0, CACurrentMediaTime()) }
        if let old {
            move(from: old)
        } else {
            shape.removeAllAnimations()
            fill.removeAllAnimations()
        }
        withoutAnimation {
            shape.path = target.path
            shape.lineWidth = target.line
        }
        let isBar = symbol == nil
        fade(shape, to: isBar ? 0.2 : 0.95, for: isBar ? Self.unfoldFade : Self.foldFade, animated: animated)
        fade(fill, to: isBar ? 0.95 : 0, for: Self.unfoldFade, after: isBar ? Self.fillDelay : 0, animated: animated)
    }

    /// Hands over all steps at once. Core Animation can't work them out by itself: it would turn
    /// slanted edges like those of the play symbol into curves.
    private func move(from old: Outline) {
        let duration = Spring.to(isFolded: symbol != nil).duration + delay
        let count = Int((duration * 60).rounded(.up))
        let steps = (0...count).map { outline(from: old, after: duration * Double($0) / Double(count)) }
        for (key, values) in [("path", steps.map(\.path) as [Any]), ("lineWidth", steps.map(\.line))] {
            let change = CAKeyframeAnimation(keyPath: key)
            change.values = values
            change.duration = duration
            shape.add(change, forKey: key)
        }
    }

    private var delay: Double { symbol == nil ? Self.unfoldDelay : 0 }

    private func outline(from old: Outline, after time: Double) -> Outline {
        old.mixed(with: target, Spring.to(isFolded: symbol != nil).progress(at: time - delay))
    }

    /// What is on the screen, also in the middle of a movement.
    private func outline(at time: Double) -> Outline {
        movement.map { outline(from: $0.from, after: time - $0.start) } ?? target
    }

    private func fade(
        _ layer: CALayer, to opacity: Float, for duration: Double, after delay: Double = 0, animated: Bool
    ) {
        if animated {
            let change = CABasicAnimation(keyPath: "opacity")
            change.fromValue = (layer.presentation() ?? layer).opacity
            change.duration = duration
            if delay > 0 {
                change.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
                change.fillMode = .backwards
            }
            change.timingFunction = CAMediaTimingFunction(name: opacity > 0.9 ? .easeIn : .easeOut)
            layer.add(change, forKey: "opacity")
        }
        withoutAnimation { layer.opacity = opacity }
    }

    private var target: Outline {
        let center = Self.symbolCenter
        /// Straight up and down on both sides, measured from the middle of the symbol.
        func piece(_ left: Double, _ leftHeight: Double, _ right: Double, _ rightHeight: Double) -> [CGPoint] {
            [(left, -leftHeight), (right, -rightHeight), (right, rightHeight), (left, leftHeight)]
                .map { CGPoint(x: center.x + $0.0, y: center.y + $0.1) }
        }
        switch symbol {
        case nil:
            // Only a line, half of it in each piece.
            let line = Self.place.height
            let left = Self.place.minX + line / 2 - center.x, right = Self.place.maxX - line / 2 - center.x
            let middle = (left + right) / 2
            return Outline(
                corners: piece(left, 0, middle, 0) + piece(middle, 0, right, 0) + piece(middle, 0, middle, 0), line: line)
        case .pause:
            return Outline(corners: piece(-6.2, 7, -2.9, 7) + piece(2.9, 7, 6.2, 7) + piece(4, 0, 4, 0), line: 2)
        case .play:
            return Outline(corners: piece(-5, 7, 1, 3.5) + piece(1, 3.5, 7, 0) + piece(1, 0, 1, 0), line: 2.5)
        case .either:
            return Outline(corners: piece(-13, 7, -1, 0) + piece(4, 7, 6, 7) + piece(11, 7, 13, 7), line: 2)
        }
    }

    private func withoutAnimation(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
