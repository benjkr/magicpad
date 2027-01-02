import AppKit
import MagicPadCore
import SwiftUI

/// The settings. The first tab shows the controls on a picture of the trackpad, where they can be moved, resized, added and removed.
/// Practicing grows the window to the full screen, shows the fingers live and hides the
/// pointer, until Esc is pressed.
@MainActor
final class SettingsWindow {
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
    /// Shows what macOS doesn't allow yet, and helps to change that.
    private let guide: PermissionGuide
    private let bubble = PermissionBubble()
    private var shownDevice: UInt?
    private var escMonitor: Any?
    private static let escKey: UInt16 = 53

    init(model: TrackpadModel, guide: PermissionGuide) {
        self.model = model
        self.guide = guide
        let frame = NSRect(origin: .zero, size: WindowLayout.window)
        window = GlassWindow(
            contentRect: frame, styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered, defer: true)
        window.title = "Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        // Empty. It only moves the buttons that close the window down to the middle of the tabs.
        window.toolbar = NSToolbar()
        window.toolbarStyle = .unified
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
        model.onBadge = { [weak self] in self?.explainBadge(at: $0) }
        model.onTab = { [weak self] in self?.show($0) }
        model.onShowsWindows = { [weak self] in self?.guide.choose($0) }
        model.onAllowMissing = { [weak self] in self?.guide.allowMissing() }
        guide.onChange = { [weak self] in self?.permissionsChanged() }
        permissionsChanged()
        NotificationCenter.default.addObserver(
            self, selector: #selector(closeBubble), name: NSWindow.willCloseNotification, object: window)
        NotificationCenter.default.addObserver(
            self, selector: #selector(comeBack), name: NSWindow.didBecomeKeyNotification, object: window)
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
        // Above the menu bar. The volume popup is higher still.
        window.level = .statusBar
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
    }

    var isVisible: Bool { window.isVisible }

    /// What is on the screen, for `PerformanceRecorder`.
    var scene: String? {
        if fullScreen.isVisible { return model.isPracticing ? "Practice" : "Practice closing" }
        guard window.isVisible else { return nil }
        return "Settings: \(model.tab.value.title)" + (window.occlusionState.contains(.visible) ? "" : ", covered by others")
    }

    func show() {
        clear()
        updatePosition()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        updateLevels()
        watchKey()
        #if DEV_BUILD
        // Tells tests where everything is on the screen.
        let layout = SceneLayout(model: model), pad = layout.smallPad
        let center = layout.inWindow(layout.smallPadCenter), buttons = layout.inWindow(WindowLayout.buttons)
        print("pad \(center.x - pad.width / 2) \(center.y - pad.height / 2) \(pad.width) \(pad.height)")
        print("window \(model.windowOrigin.x) \(model.windowOrigin.y)")
        print("buttons \(buttons.x) \(buttons.y)")
        print("size \(WindowLayout.window.width) \(WindowLayout.window.height)")
        #endif
    }

    private func show(_ tab: SettingsTab) {
        // It belongs to a control that isn't there on the other one.
        bubble.close()
        model.pointed.set(nil)
        model.pointedKey.set(nil)
        model.tab.set(tab)
    }

    /// Keeps the knobs of the sliders where the levels are, for as long as the window is open.
    private func updateLevels() {
        nextUpdate?.cancel()
        guard window.isVisible else { return }
        model.items.forEach { $0.updateLevel() }
        guide.refresh()
        let next = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.updateLevels() } }
        nextUpdate = next
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: next)
    }
    private var nextUpdate: DispatchWorkItem?

    /// Shows the keys on the keyboard as they are, for as long as the window is open.
    private func watchKey() {
        keyWatch?.invalidate()
        keyWatch = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.window.isVisible else { return timer.invalidate() }
                self.model.heldKeys.set(HeldKeys.all)
            }
        }
    }
    private var keyWatch: Timer?

    // MARK: Permissions

    private func permissionsChanged() {
        if model.badge.value != guide.badge { bubble.close() }
        model.badge.set(guide.badge)
        model.showsWindows.set(guide.showsWindows)
        let level = guide.isInSettings ? NSWindow.Level.normal : .floating
        if window.level != level { window.level = level }
    }

    /// Lets the Finder come in front of it, until the user comes back.
    func stepBack() { window.level = .normal }
    @objc private func comeBack() { permissionsChanged() }

    /// Says what the badge at this place on the screen means. A second click on it closes that again.
    private func explainBadge(at place: NSRect) {
        guard let badge = model.badge.value else { return }
        if bubble.isOpen { return bubble.close() }
        guide.wasExplained()
        bubble.show(badge, at: place, over: window, phase: model.badgePhase) { [weak self] in self?.guide.allowMissing() }
    }

    @objc private func closeBubble() { bubble.close() }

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
        bubble.close()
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

    func update(device: UInt, touches: [Touch], slide: SlideTracker.Slide?) {
        guard window.isVisible else { return }
        // With two trackpads, show the one that is being touched.
        if touches.isEmpty && device != shownDevice { return }
        if device != shownDevice {
            shownDevice = device
            if let size = Trackpads.sizes[device] { model.trackpadSize = size }
        }
        if model.isPracticing { model.setTouches(touches) }
        model.setSlide(slide)
    }

    /// Also when the trackpad went quiet and reports no fingers.
    func slideEnded() { model.setSlide(nil) }

    /// Forgets the fingers, for when the trackpad restarts and won't report them lifting.
    func clear() {
        model.setTouches([])
        model.setSlide(nil)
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

/// A value that changes while a finger moves. Each has its own object, so that only the views that
/// show it are updated, and not the whole scene.
@MainActor
class Live<Value: Equatable>: ObservableObject {
    @Published private(set) var value: Value

    init(_ value: Value) { self.value = value }

    func set(_ new: Value) {
        if value != new { value = new }
    }
}

/// Which one of several things it is. Each of them has a `Live` of its own that says whether it is that one, so that going from one
/// to the next only updates these two and not all of them.
@MainActor
final class LiveOne<Thing: Hashable>: Live<Thing?> {
    private var each: [Thing: Live<Bool>] = [:]

    func isOn(_ thing: Thing) -> Live<Bool> {
        if let known = each[thing] { return known }
        let new = Live(value == thing)
        each[thing] = new
        return new
    }

    override func set(_ new: Thing?) {
        super.set(new)
        for (thing, isOn) in each { isOn.set(thing == new) }
    }
}

@MainActor
final class TrackpadModel: ObservableObject {
    /// Only the proportions matter.
    @Published var trackpadSize = CGSize(width: 16, height: 10)
    let touches = Live<[Touch]>([])
    /// Only for the small trackpads of the demos in General: when they may be drawn.
    var beat: DemoBeat?
    let slidingFinger = Live<Int32?>(nil)
    let activity = Live(Activity.idle)
    /// The keys that are held, for the keyboard, also those that the user didn't choose.
    let heldKeys = Live<Set<TriggerKey>>([])

    /// What the text is about.
    enum Activity: Equatable {
        /// No fingers on the trackpad.
        case idle
        case outside
        case on(ControlKind)
        case severalFingers
        /// The level in percent, or nil when this Mac can't change it.
        case sliding(ControlKind, percent: Int?)
        /// Nil until it has skipped something.
        case swiping(ControlKind, Skip?)
        /// Whether it has chosen something.
        case choosing(ControlKind, Bool)
        /// Nil until the finger moves.
        case browsing(ControlKind, ListPlace?)
        case pressing(ControlKind)
    }

    @Published var hasTrackpad = true
    @Published var isPracticing = false
    /// Whether the scene fills the screen, or is on its way there.
    @Published var isExpanded = false
    /// Top-left corner of the window on the screen, with y running down.
    @Published var windowOrigin = CGPoint.zero
    @Published var screenSize = CGSize(width: 1440, height: 900)
    var onPractice: (() -> Void)?

    /// The controls on the trackpad, and those that are on their way there or back. The last one is on top.
    @Published private(set) var items: [ControlItem]
    /// Whether they are different from how they were at first.
    let isCustom: Live<Bool>
    /// The control under the pointer, on the trackpad or in the arsenal.
    let pointed = LiveOne<ControlKind>(nil)
    /// The switch on that control.
    let turnButton = Live(TurnButton.Phase.idle)
    /// What is missing for the windows in Switch Apps, which its control shows.
    let badge = Live<WindowsBadge?>(nil)
    let badgePhase = Live(TurnButton.Phase.idle)
    /// Called with its place on the screen after a click on it.
    var onBadge: ((NSRect) -> Void)?
    let tab = Live(SettingsTab.controls)
    var onTab: ((SettingsTab) -> Void)?
    /// What the General tab shows, and what its switches do.
    let jumpsToFinger = Live(false)
    let showsWindows = Live(false)
    /// The keys that work.
    let triggerKeys = Live(TriggerKey.standard)
    var onTriggerKeys: ((Set<TriggerKey>) -> Void)?
    /// How often a click tried to turn off a key that has to stay on.
    let refusedKeys = Live<[TriggerKey: Int]>([:])
    /// The one under the pointer.
    let pointedKey = LiveOne<TriggerKey>(nil)
    var onJumpsToFinger: ((Bool) -> Void)?
    var onShowsWindows: ((Bool) -> Void)?
    var onAllowMissing: (() -> Void)?
    private(set) lazy var jumpDemo = JumpDemo()
    private(set) lazy var windowsDemo = WindowsDemo()
    private(set) lazy var mover = ControlMover(model: self)
    /// Called when a control was moved, resized, added or removed.
    var onChange: (([Control]) -> Void)?

    init(controls: [Control]) {
        items = controls.map { ControlItem($0) }
        isCustom = Live(!Self.isStandard(controls))
    }

    private static func isStandard(_ controls: [Control]) -> Bool {
        Control.save(controls) == Control.save(Control.standard)
    }

    /// The controls on the trackpad.
    var controls: [Control] { items.filter(\.isPlaced).map(\.control) }

    /// Whether a control is on the trackpad or on its way there. The others are in the arsenal.
    func has(_ kind: ControlKind) -> Bool {
        items.contains { $0.kind == kind && !$0.isLeaving }
    }

    func add(_ item: ControlItem) {
        items.removeAll { $0.kind == item.kind }
        items.append(item)
        item.updateLevel()
    }

    func drop(_ item: ControlItem) { items.removeAll { $0 === item } }

    func controlsChanged() {
        // Whether one is placed isn't published by itself.
        objectWillChange.send()
        isCustom.set(!Self.isStandard(controls))
        onChange?(controls)
    }

    /// For what lights up in a plate. White hardly shows in the light window, but does on the dimmed screen.
    func fillColor(_ colorScheme: ColorScheme) -> Color {
        colorScheme == .light && !isExpanded ? .black.opacity(0.22) : .white.opacity(0.45)
    }

    func setTouches(_ touches: [Touch]) {
        self.touches.set(touches)
        updateActivity()
    }

    func setSlide(_ slide: SlideTracker.Slide?) {
        self.slide = slide
        slidingFinger.set(slide?.touchID)
        for item in items {
            let isTouched = item.kind == slide?.kind
            item.show(isTouched ? slide?.progress : nil, isTouched: isTouched)
        }
        updateActivity()
    }

    private var slide: SlideTracker.Slide?

    private func updateActivity() {
        activity.set(currentActivity)
    }

    private var currentActivity: Activity {
        if let slide {
            switch slide.progress {
            case .slide(let level): return .sliding(slide.kind, percent: Int((level * 100).rounded()))
            case .swipe(let skip): return .swiping(slide.kind, skip)
            case .choose(let choice): return .choosing(slide.kind, choice != nil)
            case .list(let place): return .browsing(slide.kind, place)
            case .press: return .pressing(slide.kind)
            case nil: return .sliding(slide.kind, percent: nil)
            }
        }
        let touches = touches.value
        if touches.isEmpty { return .idle }
        let used = controls.map { control in (control.kind, touches.filter(control.area.contains)) }
        // Like in `ControlBoard`, the highest finger goes first.
        let single = used.filter { $0.1.count == 1 }.max { $0.1[0].y < $1.1[0].y }
        if let single { return .on(single.0) }
        return used.contains { $0.1.count > 1 } ? .severalFingers : .outside
    }

    /// The largest size with the trackpad's proportions that fits.
    func pictureSize(in space: CGSize) -> CGSize {
        let scale = min(space.width / trackpadSize.width, space.height / trackpadSize.height)
        return CGSize(width: trackpadSize.width * scale, height: trackpadSize.height * scale)
    }

    /// Turns a key on or off, and returns false if it has to stay on because it is the last one.
    @discardableResult
    func turn(_ key: TriggerKey) -> Bool {
        guard let new = TriggerKey.turn(key, in: triggerKeys.value) else {
            refusedKeys.set(refusedKeys.value.merging([key: 1], uniquingKeysWith: +))
            return false
        }
        triggerKeys.set(new)
        onTriggerKeys?(new)
        return true
    }

    private func axis(of kind: ControlKind) -> PadAxis {
        items.first { $0.kind == kind }?.area.axis ?? Control(kind, x: 0.5, y: 0.5).axis
    }

    var guidance: (title: String, detail: String) {
        switch activity.value {
        case .sliding(let kind, let percent):
            guard let percent else { return (kind.missing.text, "This Mac or what is connected to it doesn't offer it.") }
            return ("\(percent)%", "Lift and slide again to go on. Let go of the key to finish.")
        case .swiping(.songs, let skip?):
            return (skip == .next ? "Next Song" : "Previous Song", "Lift your finger to swipe again.")
        case .swiping(_, let skip?): return (skip == .next ? "Next" : "Previous", "Lift your finger to swipe again.")
        case .swiping(let kind, nil):
            return (kind.gesture.instruction(axis(of: kind)), kind.hint(axis(of: kind)))
        case .choosing(let kind, true): return (kind.title, "Lift and slide again to go on. Let go of the key to stay there.")
        case .choosing(let kind, false):
            return (kind.gesture.instruction(axis(of: kind)), kind.hint(axis(of: kind)))
        case .browsing(let kind, let place):
            guard let place else { return (kind.gesture.instruction(.upright), kind.hint(.upright)) }
            switch place.hold {
            case .moving: return ("Move It", "Up or down, and lift your finger to put it there.")
            case .removing: return ("Throw It Away", "Lift your finger on the left to remove it.")
            case .done: return (kind.title, "Slide again to go on. Let go of the key to finish.")
            case .nothing: return (kind.title, "Let go of the key to play it. Right takes it out, left throws it away.")
            }
        case .pressing(let kind): return (kind.title, "Lift your finger to do it.")
        default: break
        }
        guard hasTrackpad else {
            return ("No Trackpad Found", "Connect a trackpad to use MagicPad.")
        }
        guard isPracticing else {
            switch mover.drag.value {
            case .adding(let kind, isOff: true): return (kind.title, "Drag it onto the trackpad.")
            case .moving(let kind, isOff: true): return ("Remove \(kind.title)", "Let go to put it back with the others.")
            case .adding(let kind, _), .moving(let kind, _): return (kind.title, "Let go where you want it.")
            case .noRoom(let kind): return ("No Room for \(kind.title)", "Remove a control or make one smaller first.")
            case nil: break
            }
            if badgePhase.value != .idle, let badge = badge.value {
                return (badge.title, "Click to see how.")
            }
            if let kind = pointed.value {
                let axis = axis(of: kind)
                if turnButton.value != .idle {
                    return ("Rotate \(kind.title)", "Click to \(kind.gesture.instruction(axis.other).lowercased()) instead.")
                }
                // The arsenal already says its name.
                return (!has(kind) ? kind.gesture.instruction(axis) : kind.title, kind.hint(axis))
            }
            if let key = pointedKey.value {
                let isOn = triggerKeys.value.contains(key)
                return (key.title, !isOn ? "Click to turn it on." : triggerKeys.value.count > 1 ? "Click to turn it off." : "One key has to stay on.")
            }
            return ("Your Controls", "Drag controls onto the trackpad, or off it to remove them.")
        }
        switch activity.value {
        case .outside: return ("Touch a Control", "The dot in the middle of your finger has to be inside it.")
        case .on(let kind): return ("Hold \(TriggerKey.name(of: triggerKeys.value)) and \(kind.gesture.verb)", kind.hint(axis(of: kind)))
        case .severalFingers: return ("Use One Finger", "Every control is used with a single finger.")
        default: return ("Touch the Trackpad", "Your fingers show up here.")
        }
    }
}

private extension GestureKind {
    func instruction(_ axis: PadAxis) -> String {
        self == .press ? verb : "\(verb) \(axis == .across ? "Left or Right" : "Up or Down")"
    }

    var verb: String {
        switch self {
        case .slide, .choose, .list: return "Slide"
        case .swipe: return "Swipe"
        case .press: return "Press"
        }
    }
}
