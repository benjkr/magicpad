import AppKit
import MagicPadCore

/// The popup of the queue: the notch opens into a card with the song that is playing, and a drawer of glass with the next ones slides
/// out from behind it. On a screen without a notch, it comes out of the middle of the upper edge.
@MainActor
final class QueueDrawer: NSObject {
    private var panel: NSPanel?
    private var view: QueueView?

    override init() {
        super.init()
        SongCovers.shared.onCover = { [weak self] in self?.view?.show(coverOf: $0) }
    }

    var isOpen: Bool { view?.isOpen ?? false }

    /// What is on the screen, for `PerformanceRecorder`.
    var scene: String? { panel?.isVisible == true ? isOpen ? "Queue" : "Queue closing" : nil }

    /// Draws it once without showing it, because the first time takes longest.
    func warmUp() {
        guard panel == nil, let view = moveToScreen() else { return }
        panel?.alphaValue = 0.01
        view.open(SongList([.init(uri: "", id: "", title: " ", artist: " "), .init(uri: "", id: " ", title: " ", artist: " ")]), isPlaying: false)
        perform(#selector(close), with: nil, afterDelay: 0.5)
    }

    /// When a finger came down, or when there is a newer list before it moved.
    func open(_ list: SongList) {
        cancel()
        guard let view = moveToScreen() else { return }
        panel?.alphaValue = 1
        view.open(list, isPlaying: SongQueue.shared.isPlaying)
    }

    /// Call this with every movement of the finger.
    func show(_ place: ListPlace) { view?.show(place) }

    /// When the finger lifted and changed something. It stays open.
    func did(_ action: ListAction) { view?.did(action) }

    /// When the key was let go. Shows what that did, and goes away a moment later.
    func finish(_ action: ListAction?) {
        guard isOpen, let view else { return }
        view.finish(action)
        cancel()
        perform(#selector(shut), with: nil, afterDelay: action == nil ? 0.2 : 1.3)
    }

    /// Right away, because something else takes its place.
    @objc func shut() {
        cancel()
        guard let view, view.isOpen else { return }
        view.close()
        perform(#selector(close), with: nil, afterDelay: 0.9)
    }

    /// Without any movement, to make room for a message in the same place.
    func vanish() {
        cancel()
        close()
    }

    @objc private func close() {
        view?.stop()
        panel?.orderOut(nil)
    }

    private func cancel() { NSObject.cancelPreviousPerformRequests(withTarget: self) }

    private func moveToScreen() -> QueueView? {
        // It stays where it is while it is open.
        if let view, view.isOpen { return view }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return nil }
        let (notch, middle) = screen.popupNotch
        if view?.notch != notch {
            panel?.orderOut(nil)
            let new = QueueView(notch: notch)
            let panel = GlassPanel(contentRect: new.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            panel.contentView = new
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.liesOverEverything()
            (self.panel, view) = (panel, new)
        }
        guard let panel, let view else { return nil }
        panel.setFrameOrigin(NSPoint(
            x: (middle - panel.frame.width / 2).rounded(), y: screen.frame.maxY - panel.frame.height))
        panel.showInEverySpace()
        return view
    }
}
