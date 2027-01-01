import AppKit
import MagicPadCore

/// The small popup that says what a finger did. macOS only shows its own for the volume keys.
///
/// It comes out of the notch of the screen with the pointer, or out of the upper edge if it has none. This decides what it
/// shows and for how long. `PopupView` draws it.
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

    /// For the screen that was used last.
    private var popup = Popup(notch: Notch(size: CGSize(width: 190, height: 32), isReal: false))
    private var state = PopupState()
    /// What the popup turns into, right after it appears.
    private var nextSymbol: PlaybackSymbol?
    /// Whether the control has closed, so that the popup goes away in a moment.
    private var isHiding = false
    /// Whether a press or swipe hasn't said yet what it did. If the popup closed meanwhile, it would open again right after.
    private var isExpecting = false
    /// Whether the name of the song after a skip is there.
    private var hasNewSong = false
    /// When what it shows changed last.
    private var changed = 0.0

    /// What is on the screen, for `PerformanceRecorder`.
    var scene: String? {
        guard popup.isVisible else { return nil }
        guard popup.isOpen else { return "Popup closing or empty" }
        switch state.status {
        case .level(let kind): return "Popup: \(kind.title)"
        case .playback: return "Popup: play or pause"
        case .skip: return "Popup: next or previous song"
        case .message: return "Popup: message"
        }
    }

    /// Call this once, so that the popup is as quick the first time as it is later.
    func warmUp() {
        guard let screen = moveToScreen() else { return }
        popup.rehearse(on: screen)
        hide(after: 0.5)
    }

    /// Gets the popup ready, still invisible, so that it can appear at once. `hide()` puts it away again.
    func prepare() {
        findSong()
        guard !popup.isVisible else { return }
        moveToScreen()
    }

    func show(_ content: Content) {
        untouch()
        for step in [#selector(showNextSymbol), #selector(fadeOut), #selector(close)] { cancel(step) }
        if !popup.isVisible { moveToScreen() }
        let old = popup.isOpen ? state.status : nil
        nextSymbol = nil
        isHiding = false
        isExpecting = false
        changed = CACurrentMediaTime()
        var isSkip = false
        switch content {
        case .level(let kind, let level):
            state.status = .level(kind)
            state.level = level
        case .message(let readout): state.status = .message(readout)
        case .skip(let skip):
            state.status = .skip(skip)
            isSkip = true
            hasNewSong = false
        case .playback(let isPlaying, let volume):
            if let volume { state.level = volume }
            let symbol = isPlaying.map { $0 ? PlaybackSymbol.play : .pause } ?? .either
            nextSymbol = symbol
            switch old {
            case .level, .playback: state.status = .playback(symbol)
            default:
                // Starts as the volume, or else as what it was, so that you see it change.
                state.status = old == nil && volume != nil ? .level(.volume) : .playback(symbol.opposite)
                perform(#selector(showNextSymbol), with: nil, afterDelay: 0.05)
            }
        }
        popup.show(state, isSkip: isSkip)
        if old == nil { findSongSoon() }
    }

    /// A finger came down on a slider. After a tap that played or paused, the symbol stays for as long as this could be
    /// another tap, so that it changes straight to the other one.
    func touch(_ kind: ControlKind, _ level: Double) {
        guard popup.isOpen, case .playback = state.status else { return show(.level(kind, level)) }
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.show(.level(kind, level)) } }
        touching = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    func untouch() {
        touching?.cancel()
        touching = nil
    }
    private var touching: DispatchWorkItem?

    @objc private func showNextSymbol() {
        guard let nextSymbol else { return }
        state.status = .playback(nextSymbol)
        popup.show(state)
    }

    /// Call this when something was pressed or swiped that says what it did a moment later.
    func expect() {
        isExpecting = true
        changed = CACurrentMediaTime()
    }

    /// Goes away. A level does that at once, because the user has seen it all along. What has only just appeared stays until it
    /// could be read.
    func hide(after delay: Double? = nil) {
        cancel(#selector(fadeOut))
        cancel(#selector(close))
        untouch()
        isHiding = true
        perform(#selector(fadeOut), with: nil, afterDelay: delay ?? max(0, changed + linger - CACurrentMediaTime()))
    }

    private var linger: Double {
        if isExpecting { return 0.7 }
        // The popup may still show the volume, right before it turns into the symbol.
        if nextSymbol != nil { return 0.6 }
        switch state.status {
        case .level: return 0
        // Some apps take a while to say which song it is now.
        case .skip where state.song != nil: return hasNewSong ? 0.9 : 1.7
        default: return 0.7
        }
    }

    @objc private func fadeOut() {
        cancel(#selector(findSong))
        cancel(#selector(showNextSymbol))
        isExpecting = false
        popup.hide()
        perform(#selector(close), with: nil, afterDelay: Popup.fadeTime)
    }

    @objc private func close() { popup.close() }

    private func cancel(_ step: Selector) {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: step, object: nil)
    }

    // MARK: The song

    /// Another song can start while the popup is there, and some apps have its cover only a moment later.
    private func findSongSoon() {
        cancel(#selector(findSong))
        perform(#selector(findSong), with: nil, afterDelay: 0.12)
    }

    @objc private func findSong() {
        NowPlaying.shared.look { [weak self] in self?.found($0) }
        if popup.isOpen { findSongSoon() }
    }

    private func found(_ song: Song?) {
        guard song?.id != state.song?.id else { return }
        state.song = song
        hasNewSong = true
        guard popup.isOpen else { return }
        popup.show(state)
        changed = CACurrentMediaTime()
        // The name of a new song has just appeared.
        if case .skip = state.status, isHiding { hide() }
    }

    // MARK: Where it is

    @discardableResult
    private func moveToScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
        else { return nil }
        let notch = screen.popupNotch.notch
        if popup.notch != notch {
            popup.close()
            popup = Popup(notch: notch)
        }
        popup.prepare(on: screen)
        return screen
    }
}
