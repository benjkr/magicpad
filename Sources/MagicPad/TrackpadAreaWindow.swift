import AppKit
import MagicPadCore
import SwiftUI

/// Shows the volume area on a picture of the trackpad. The area's edges can be dragged.
/// Practicing grows the window to the full screen, shows the fingers live and hides the
/// pointer, until Esc is pressed.
@MainActor
final class TrackpadAreaWindow {
    /// What a slide in progress is doing. `level` is nil when the output has no volume control.
    struct Slide: Equatable {
        var touchID: Int32
        var level: Double?
    }

    /// Called with true when practicing starts and false when it stops.
    var onPractice: ((Bool) -> Void)?

    private let window: NSWindow
    /// Covers the screen while practicing. It draws the same scene as `window`, so it can take
    /// over without a visible change and grow from there.
    private let fullScreen: NSWindow
    /// Glass can't bend other glass in the same window, so the fingers have their own on top.
    private let fingers: NSWindow
    private let stages = [Stage(), Stage()]
    private let model: TrackpadModel
    private var shownDevice: UInt?
    private var escMonitor: Any?
    private static let escKey: UInt16 = 53

    init(area: VolumeArea, onAreaChange: @escaping (VolumeArea) -> Void) {
        model = TrackpadModel(area: area, onAreaChange: onAreaChange)
        let frame = NSRect(origin: .zero, size: SceneLayout.windowSize)
        window = GlassWindow(
            contentRect: frame, styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered, defer: true)
        window.title = "Trackpad Area"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isOpaque = false
        window.backgroundColor = .clear
        let content = FirstClickHostingView(rootView: WindowView(model: model))
        // Otherwise it also makes room for the title bar.
        content.sizingOptions = []
        window.contentView = content
        window.level = .floating
        window.isReleasedWhenClosed = false
        // Also where it is so clear that clicks would go to the window behind it.
        window.ignoresMouseEvents = false
        window.center()

        fullScreen = FullScreenWindow(
            contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        fingers = GlassPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        fingers.ignoresMouseEvents = true
        fingers.hidesOnDeactivate = false
        stages[0].addScene(model)
        stages[1].addFingers(model)
        Self.cover(fullScreen, with: stages[0])
        Self.cover(fingers, with: stages[1])

        model.onPractice = { [weak self] in self?.startPracticing() }
        // Never leave the pointer hidden once the user is somewhere else.
        NotificationCenter.default.addObserver(
            self, selector: #selector(stopPracticing),
            name: NSWindow.didResignKeyNotification, object: fullScreen)
        for name in [NSWindow.didMoveNotification, NSWindow.didChangeScreenNotification] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(updatePosition), name: name, object: window)
        }
    }

    private static func cover(_ window: NSWindow, with stage: Stage) {
        stage.wantsLayer = true
        window.contentView = stage
        // Above the menu bar. The volume popup has the same level, but comes to the front later.
        window.level = .statusBar
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
    }

    func show() {
        clear()
        updatePosition()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: Practicing

    /// Draws the full screen ahead of time, so that growing starts without a delay.
    private func prepareFullScreen(on screen: NSScreen) {
        for covering in [fullScreen, fingers] where covering.frame != screen.frame {
            covering.setFrame(screen.frame, display: true)
        }
    }

    private func startPracticing() {
        guard !model.isPracticing, let screen = window.screen else { return }
        NSApp.activate(ignoringOtherApps: true)
        updatePosition()
        model.isPracticing = true
        onPractice?(true)
        NSCursor.hide()
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == Self.escKey else { return event }
            self?.stopPracticing()
            return nil
        }

        prepareFullScreen(on: screen)
        for stage in stages { stage.show(isExpanded: false, animated: false) }
        fullScreen.makeKeyAndOrderFront(nil)
        fingers.orderFront(nil)
        // Glass over the same glass looks darker, so they shouldn't overlap for long.
        window.alphaValue = 0
        // Next time around, so the first frame is still the size of the window.
        DispatchQueue.main.async { [model, stages] in
            MainActor.assumeIsolated {
                guard model.isPracticing else { return }
                model.isExpanded = true
                for stage in stages { stage.show(isExpanded: true, animated: true) }
            }
        }
    }

    @objc private func stopPracticing() {
        guard model.isPracticing else { return }
        model.isPracticing = false
        model.setTouches([])
        // Next time around, so the text changes at once instead of along with the movement.
        DispatchQueue.main.async { [model, stages] in
            MainActor.assumeIsolated {
                guard !model.isPracticing else { return }
                model.isExpanded = false
                for stage in stages { stage.show(isExpanded: false, animated: true) }
            }
        }
        onPractice?(false)
        NSCursor.unhide()
        if let escMonitor { NSEvent.removeMonitor(escMonitor) }
        escMonitor = nil

        DispatchQueue.main.asyncAfter(deadline: .now() + SceneLayout.shrinkTime) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.model.isPracticing else { return }
                self.window.alphaValue = 1
                if self.fullScreen.isKeyWindow { self.window.makeKey() }
                self.fullScreen.orderOut(nil)
                self.fingers.orderOut(nil)
            }
        }
    }

    /// Tells the scene where the window is, so that it can grow from there.
    @objc private func updatePosition() {
        guard let screen = window.screen ?? NSScreen.main else { return }
        let origin = CGPoint(
            x: window.frame.minX - screen.frame.minX, y: screen.frame.maxY - window.frame.maxY)
        if model.windowOrigin != origin { model.windowOrigin = origin }
        if model.screenSize != screen.frame.size { model.screenSize = screen.frame.size }
        prepareFullScreen(on: screen)
    }

    // MARK: Fingers

    func update(device: UInt, touches: [Touch], slide: Slide?) {
        guard window.isVisible else { return }
        // With two trackpads, show the one that is being touched.
        if touches.isEmpty && device != shownDevice { return }
        if device != shownDevice {
            shownDevice = device
            if let size = Trackpads.sizes[device] { model.trackpadSize = size }
        }
        if model.isPracticing { model.setTouches(touches) }
        if model.slide != slide { model.slide = slide }
    }

    /// Forgets the fingers, for when the trackpad restarts and won't report them lifting.
    func clear() {
        model.setTouches([])
        model.slide = nil
        model.hasTrackpad = Trackpads.count > 0
        // Until a trackpad is touched, draw the shape of one that is connected.
        if shownDevice == nil, let size = Trackpads.sizes.values.first { model.trackpadSize = size }
    }
}

/// Lets the first click work when another app is in front, instead of only selecting the window.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Windows without a title bar normally can't be the active one, which has to get the Esc key.
private final class FullScreenWindow: GlassWindow {
    override var canBecomeKey: Bool { true }
}

/// Changes with every report from the trackpad, so only the fingers themselves follow it.
@MainActor
final class TouchFeed: ObservableObject {
    @Published var touches: [Touch] = []
}

@MainActor
final class TrackpadModel: ObservableObject {
    /// Only the proportions matter.
    @Published var trackpadSize = CGSize(width: 16, height: 10)
    let feed = TouchFeed()
    /// How many fingers are on the volume area, or nil when none are on the trackpad.
    @Published private var fingersInside: Int?
    @Published var slide: TrackpadAreaWindow.Slide?
    @Published var hasTrackpad = true
    @Published var isPracticing = false
    /// Whether the scene fills the screen, or is on its way there.
    @Published var isExpanded = false
    /// Top-left corner of the window on the screen, with y running down.
    @Published var windowOrigin = CGPoint.zero
    @Published var screenSize = CGSize(width: 1440, height: 900)
    @Published var area: VolumeArea {
        didSet { if area != oldValue { onAreaChange(area) } }
    }
    var onPractice: (() -> Void)?
    private let onAreaChange: (VolumeArea) -> Void

    init(area: VolumeArea, onAreaChange: @escaping (VolumeArea) -> Void) {
        self.area = area
        self.onAreaChange = onAreaChange
    }

    func setTouches(_ touches: [Touch]) {
        feed.touches = touches
        let inside = touches.isEmpty ? nil : touches.filter(area.contains).count
        if fingersInside != inside { fingersInside = inside }
    }

    /// The largest size with the trackpad's proportions that fits.
    func pictureSize(in space: CGSize) -> CGSize {
        let scale = min(space.width / trackpadSize.width, space.height / trackpadSize.height)
        return CGSize(width: trackpadSize.width * scale, height: trackpadSize.height * scale)
    }

    var guidance: (title: String, detail: String) {
        if let slide {
            guard let level = slide.level else {
                return ("No Volume Control", "The volume of this output can't be changed from the Mac.")
            }
            return ("\(Int((level * 100).rounded()))%", "Lift your finger or let go of the key to finish.")
        }
        guard hasTrackpad else {
            return ("No Trackpad Found", "Connect a trackpad to use MagicPad.")
        }
        guard isPracticing else {
            return ("Volume Area", "Drag its edges to resize it, or practice with your fingers.")
        }
        guard let fingersInside else {
            return ("Touch the Trackpad", "Your fingers show up here.")
        }
        switch fingersInside {
        case 0: return ("Move Into the Colored Area", "The dot in the middle of your finger has to be inside it.")
        case 1: return ("Hold Right Option and Slide", "Or press once to play or pause.")
        default: return ("Use One Finger", "Slides start with a single finger in the colored area.")
        }
    }
}
