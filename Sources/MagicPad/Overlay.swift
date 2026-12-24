import AppKit
import MagicPadCore
import SwiftUI

/// The small glass popup in the top-right corner of the screen. macOS only shows its own for
/// the volume keys.
@MainActor
final class Overlay: NSObject {
    enum Content {
        case volume(Double)
        case noVolumeControl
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
        switch content {
        case .volume(let level):
            showVolume(level)
            showSymbol(nil)
        case .noVolumeControl:
            showVolume(nil)
            showSymbol(nil)
        case .playback(let isPlaying, let volume):
            showVolume(volume)
            let symbol = isPlaying.map { $0 ? PlaybackSymbol.play : .pause } ?? .either
            nextSymbol = symbol
            if model.isShown, !wasSkip {
                showSymbol(symbol)
            } else {
                // Starts as the volume, or else as what it was, so that you see it change.
                showSymbol(volume == nil || wasSkip ? symbol.opposite : nil)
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

    private func showVolume(_ level: Double?) {
        if let level { bar.level = level }
        let waves = level.map { Int(($0 * 3).rounded(.up)) }
        if model.waves != waves { model.waves = waves }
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
    /// How many of the speaker's three waves are lit, or nil when the output has no volume control.
    @Published var waves: Int? = 0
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
        } else if model.waves == nil, model.symbol == nil {
            Label("No Volume Control", systemImage: "speaker.slash.fill")
                .padding(.horizontal, 20)
                .frame(height: VolumeBar.popupSize.height)
                .panelGlass(in: Capsule())
                .overlay(GlassRim(shape: Capsule()))
        } else {
            volume
        }
    }

    /// The volume. After playing or pausing, its bar folds up into the symbol, and the glass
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
            .animation(
                model.isAnimated ? .spring(response: isFolded ? 0.42 : 0.3, dampingFraction: isFolded ? 0.78 : 1) : nil,
                value: isFolded)
    }

    private func contents(isFolded: Bool) -> some View {
        let waves = model.waves ?? 0
        return VolumeBarView(bar: bar)
            .overlay(alignment: .leading) {
                Image(
                    systemName: waves == 0 ? "speaker.slash.fill" : "speaker.wave.3.fill",
                    variableValue: Double(waves) / 3)
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 26)
                    .padding(.leading, 17)
                    .opacity(isFolded ? 0 : 1)
                    .animation(model.isAnimated ? .easeOut(duration: 0.12) : nil, value: isFolded)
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

/// The bar that shows the level, and folds up into a play or pause symbol. It is as large as the whole
/// popup, and only changes the shape of a layer. Core Animation does the movement.
private final class VolumeBar: NSView {
    static let popupSize = CGSize(width: 280, height: 48)
    private static let place = CGRect(x: 55, y: 21, width: 208, height: 6)
    private static let symbolCenter = CGPoint(x: 242, y: 24)
    private static let foldTime = 0.38

    var level = 0.0 {
        didSet { if level != oldValue, symbol == nil { follow() } }
    }

    private var symbol: PlaybackSymbol?
    private let track = CALayer()
    private let shape = CAShapeLayer()
    /// When the current movement is over.
    private var movesUntil = 0.0

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        track.frame = Self.place
        track.cornerRadius = Self.place.height / 2
        shape.lineJoin = .round
        layer?.addSublayer(track)
        layer?.addSublayer(shape)
        draw()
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
        let color = isDark ? NSColor.white : .black
        withoutAnimation {
            // Otherwise the symbol is blurry on Retina screens.
            shape.contentsScale = window?.backingScaleFactor ?? 2
            track.backgroundColor = color.withAlphaComponent(0.2).cgColor
            // The line lies half on top of the pieces, so only the whole can be see-through.
            shape.opacity = 0.95
            shape.fillColor = color.cgColor
            shape.strokeColor = color.cgColor
        }
    }

    /// Turns into the symbol, or back into the bar if it is nil.
    func show(_ symbol: PlaybackSymbol?, animated: Bool) {
        guard symbol != self.symbol else { return }
        self.symbol = symbol
        if animated {
            // Folding goes a little too far and back, like a spring. Unfolding starts gently, so that
            // the glass is always ahead of the bar.
            move(for: Self.foldTime, symbol == nil
                ? CAMediaTimingFunction(name: .easeInEaseOut)
                : CAMediaTimingFunction(controlPoints: 0.3, 1.15, 0.5, 1))
            movesUntil = CACurrentMediaTime() + Self.foldTime
        } else {
            shape.removeAllAnimations()
            movesUntil = 0
        }
        draw()
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(symbol == nil ? Self.foldTime : 0.12)
        track.opacity = symbol == nil ? 1 : 0
        CATransaction.commit()
    }

    /// Goes to the new level, also while the bar is still unfolding.
    private func follow() {
        let left = movesUntil - CACurrentMediaTime()
        if left > 0 { move(for: left, CAMediaTimingFunction(name: .linear)) }
        draw()
    }

    /// Moves from what is on the screen now to what is drawn next.
    private func move(for duration: Double, _ timing: CAMediaTimingFunction) {
        let now = shape.presentation() ?? shape
        for (key, value) in [("path", now.path as Any), ("lineWidth", now.lineWidth as Any)] {
            let change = CABasicAnimation(keyPath: key)
            change.fromValue = value
            change.duration = duration
            change.timingFunction = timing
            shape.add(change, forKey: key)
        }
    }

    private func draw() {
        let (pieces, line) = outline
        let path = CGMutablePath()
        for piece in pieces {
            path.addLines(between: piece)
            path.closeSubpath()
        }
        withoutAnimation {
            shape.path = path
            shape.lineWidth = line
        }
    }

    /// Always three pieces with four corners, because only shapes with the same number of points can
    /// turn into each other. Points in the same place would count as one, so they always keep a little
    /// distance. The line around the pieces makes the corners round.
    private var outline: (pieces: [[CGPoint]], line: Double) {
        let center = Self.symbolCenter
        /// Straight up and down on both sides, measured from the middle of the symbol.
        func piece(_ left: Double, _ leftHeight: Double, _ right: Double, _ rightHeight: Double) -> [CGPoint] {
            let right = max(right, left + 0.1), leftHeight = max(leftHeight, 0.05)
            let rightHeight = max(rightHeight, 0.05)
            return [(left, -leftHeight), (right, -rightHeight), (right, rightHeight), (left, leftHeight)]
                .map { CGPoint(x: center.x + $0.0, y: center.y + $0.1) }
        }
        switch symbol {
        case nil:
            // Only a line, half of it in each piece.
            let width = Self.place.width * level
            let line = min(Self.place.height, width)
            let left = Self.place.minX + line / 2 - center.x
            let right = left + width - line
            let middle = (left + right) / 2
            return ([piece(left, 0, middle, 0), piece(middle, 0, right, 0), piece(middle, 0, middle, 0)], line)
        case .pause:
            return ([piece(-6.2, 7, -2.9, 7), piece(2.9, 7, 6.2, 7), piece(4, 0, 4, 0)], 2)
        case .play:
            return ([piece(-5, 7, 1, 3.5), piece(1, 3.5, 7, 0), piece(1, 0, 1, 0)], 2.5)
        case .either:
            return ([piece(-13, 7, -1, 0), piece(4, 7, 6, 7), piece(11, 7, 13, 7)], 2)
        }
    }

    private func withoutAnimation(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
