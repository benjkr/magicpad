import AppKit

// AppKit's windows never reach the real screen. They only remember that they are open, and their layers go into the simulation.

@MainActor
enum FakeWindows {
    final class State {
        weak var window: NSWindow?
        let layer = CALayer()
        var isOpen = false
        var opacity = 1.0
        var order = 0
        /// Without one, a window gets no clicks. No real window has a number this high.
        let number: Int
        init(_ window: NSWindow, number: Int) { (self.window, self.number) = (window, number) }
    }
    private static var states: [ObjectIdentifier: State] = [:]
    private static var turn = 0, opened = 0
    private static weak var keyWindow: NSWindow?
    private(set) static var cursor = NSCursor.arrow
    private(set) static var isPointerHidden = false
    private static var monitors: [(token: NSObject, mask: NSEvent.EventTypeMask, handler: (NSEvent) -> NSEvent?)] = []

    /// Starts what is due, and lets AppKit and SwiftUI update their views.
    static func runLoop() {
        for _ in 0..<100 { if CFRunLoopRunInMode(.defaultMode, 0, true) != .handledSource { break } }
    }

    private static func state(of window: NSWindow) -> State {
        if let known = states[ObjectIdentifier(window)], known.window === window { return known }
        opened += 1
        let new = State(window, number: 900_000 + opened)
        states[ObjectIdentifier(window)] = new
        return new
    }

    private static func open(_ window: NSWindow, isKey: Bool = false) {
        let state = state(of: window)
        turn += 1
        state.order = turn
        state.isOpen = true
        window.contentView?.superview?.wantsLayer = true
        window.displayIfNeeded()
        // At once, as on a real screen: an animation that starts right after this asks its layers where they are now.
        simAtOnce { arrange(in: Sim.shared.stage) }
        CATransaction.flush()
        if isKey, window.canBecomeKey { makeKey(window) }
    }

    /// Another app is in front now.
    static func resign() { makeKey(nil) }

    private static func makeKey(_ window: NSWindow?) {
        guard window !== keyWindow else { return }
        let old = keyWindow
        keyWindow = window
        if let old { NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: old) }
        if let window { NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window) }
    }

    private static func close(_ window: NSWindow) {
        state(of: window).isOpen = false
        if window === keyWindow { makeKey(nil) }
    }

    /// Puts the layers of all open windows where they are on the screen.
    static func arrange(in stage: CALayer) {
        let open = states.values.filter { $0.isOpen && $0.window != nil }
            .sorted { ($0.window!.level.rawValue, $0.order) < ($1.window!.level.rawValue, $1.order) }
        for state in states.values where !(state.isOpen && state.window != nil) { state.layer.removeFromSuperlayer() }
        for (index, state) in open.enumerated() {
            guard let window = state.window, let content = window.contentView?.superview?.layer else { continue }
            if content.superlayer !== state.layer { state.layer.addSublayer(content) }
            if state.layer.superlayer !== stage { stage.addSublayer(state.layer) }
            state.layer.zPosition = CGFloat(index)
            if state.layer.frame != window.frame { state.layer.frame = window.frame }
            // Not as one picture: what is behind the glass has to stay visible through it.
            state.layer.allowsGroupOpacity = false
            if state.layer.opacity != Float(state.opacity) { state.layer.opacity = Float(state.opacity) }
        }
    }

    // MARK: Pointer and keys

    private static func bottomLeft(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x, y: Sim.screen.height - point.y) }

    private static func windowUnder(_ point: CGPoint) -> NSWindow? {
        states.values.filter { $0.isOpen && $0.opacity > 0 && $0.window.map { !$0.ignoresMouseEvents && $0.frame.contains(point) } == true }
            .max { ($0.window!.level.rawValue, $0.order) < ($1.window!.level.rawValue, $1.order) }?.window
    }

    private static func event(_ type: NSEvent.EventType, in window: NSWindow?, at point: CGPoint) -> NSEvent {
        let place = window.map { CGPoint(x: point.x - $0.frame.minX, y: point.y - $0.frame.minY) } ?? point
        eventWindow = window
        return NSEvent.mouseEvent(
            with: type, location: place, modifierFlags: [], timestamp: CACurrentMediaTime(), windowNumber: window?.windowNumber ?? 0, context: nil,
            eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
    }

    /// Events only know the number of their window, which these windows don't have.
    private static weak var eventWindow: NSWindow?

    /// False if a monitor has swallowed it.
    private static func passesMonitors(_ event: NSEvent) -> Bool {
        for monitor in monitors where monitor.mask.contains(NSEvent.EventTypeMask(rawValue: 1 << event.type.rawValue)) {
            if monitor.handler(event) == nil { return false }
        }
        return true
    }

    /// Where the button went down. Gets everything until it is up again.
    private static var held: (window: NSWindow, view: NSView)?
    private static var entered: [(area: NSTrackingArea, view: NSView)] = []

    /// The way AppKit does it, which includes what SwiftUI recognizes gestures with. It only sends clicks to windows that a bit in
    /// them says are on the screen, so that is set meanwhile.
    private static func deliver(_ event: NSEvent, to window: NSWindow) {
        guard let flags = class_getInstanceVariable(NSWindow.self, "_wFlags") else { fatalError("macOS keeps its windows in another way now") }
        let place = Unmanaged.passUnretained(window).toOpaque().advanced(by: ivar_getOffset(flags)).assumingMemoryBound(to: UInt32.self)
        let isVisible: UInt32 = 1 << 2, old = place.pointee & isVisible
        place.pointee |= isVisible
        window.sendEvent(event)
        place.pointee = place.pointee & ~isVisible | old
    }

    static func button(_ type: NSEvent.EventType, at point: CGPoint) {
        if let lock = PointerLock.shared, type == .leftMouseDown, lock.shield?.contains(point) == true { lock.onPress?(); return }
        let point = bottomLeft(point)
        if type == .leftMouseDown {
            guard let window = windowUnder(point) else { return makeKey(nil) }
            let event = event(type, in: window, at: point)
            if window.canBecomeKey { makeKey(window) }
            guard passesMonitors(event), let view = window.contentView?.superview?.hitTest(event.locationInWindow) else { return }
            // Apple's switch would wait for the button to be released, and with that stop the time.
            if let control = view as? NSSwitch {
                control.state = control.state == .on ? .off : .on
                control.sendAction(control.action, to: control.target)
                return
            }
            held = (window, view)
            deliver(event, to: window)
        } else {
            let event = event(type, in: held?.window, at: point)
            let old = held
            held = nil
            if passesMonitors(event), let old { deliver(event, to: old.window) }
            track(point)
        }
    }

    static func movePointer(to point: CGPoint, isDown: Bool) {
        let point = bottomLeft(point)
        if isDown {
            let event = event(.leftMouseDragged, in: held?.window, at: point)
            if passesMonitors(event), let held { deliver(event, to: held.window) }
        } else {
            track(point)
        }
    }

    /// Tells the views under the pointer that it is there.
    private static func track(_ point: CGPoint) {
        let window = windowUnder(point)
        let moved = event(.mouseMoved, in: window, at: point)
        _ = passesMonitors(moved)
        var under: [(area: NSTrackingArea, view: NSView)] = []
        func look(_ view: NSView) {
            guard !view.isHidden else { return }
            for area in view.trackingAreas {
                let rect = area.options.contains(.inVisibleRect) || area.rect.isEmpty ? view.bounds : area.rect
                if view.isMousePoint(view.convert(moved.locationInWindow, from: nil), in: rect) { under.append((area, view)) }
            }
            view.subviews.forEach(look)
        }
        if let top = window?.contentView { look(top) }
        func tell(_ area: NSTrackingArea, _ type: NSEvent.EventType) {
            guard let event = NSEvent.enterExitEvent(
                with: type, location: moved.locationInWindow, modifierFlags: [], timestamp: moved.timestamp, windowNumber: 0, context: nil,
                eventNumber: 0, trackingNumber: Int(bitPattern: Unmanaged.passUnretained(area).toOpaque()), userData: nil),
                let owner = area.owner as? NSResponder else { return }
            switch type {
            case .mouseEntered: owner.mouseEntered(with: event)
            case .mouseExited: owner.mouseExited(with: event)
            default: owner.cursorUpdate(with: event)
            }
        }
        for old in entered where !under.contains(where: { $0.view === old.view }) && old.area.options.contains(.mouseEnteredAndExited) {
            tell(old.area, .mouseExited)
        }
        let new = under.filter { new in !entered.contains { $0.view === new.view } }
        entered = under
        for one in new where one.area.options.contains(.mouseEnteredAndExited) { tell(one.area, .mouseEntered) }
        for one in new.suffix(1) where one.area.options.contains(.cursorUpdate) { tell(one.area, .cursorUpdate) }
        for one in under where one.area.options.contains(.mouseMoved) { (one.area.owner as? NSResponder)?.mouseMoved(with: moved) }
        if under.isEmpty { cursor = .arrow }
    }

    static func key(_ code: UInt16, _ characters: String) {
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: CACurrentMediaTime(), windowNumber: 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { return }
        if passesMonitors(event) { keyWindow?.firstResponder?.keyDown(with: event) }
    }

    // MARK: What AppKit asks

    private static func replace(_ type: AnyClass, _ name: String, _ block: Any) {
        let name = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(type, name) else { fatalError("macOS has no \(type) \(name)") }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    static func install() {
        func window(_ name: String, _ work: @escaping (NSWindow) -> Void) {
            replace(NSWindow.self, name, { work($0) } as @convention(block) (NSWindow) -> Void)
        }
        window("orderFront:") { open($0) }
        window("orderBack:") { open($0) }
        window("orderFrontRegardless") { open($0) }
        window("makeKeyAndOrderFront:") { open($0, isKey: true) }
        window("makeKeyWindow") { makeKey($0) }
        window("orderOut:") { close($0) }
        window("close") { close($0) }
        replace(NSWindow.self, "orderWindow:relativeTo:", { window, place, _ in
            if place == NSWindow.OrderingMode.out.rawValue { close(window) } else { open(window) }
        } as @convention(block) (NSWindow, Int, Int) -> Void)

        replace(NSWindow.self, "windowNumber", { state(of: $0).number } as @convention(block) (NSWindow) -> Int)
        replace(NSWindow.self, "isVisible", { state(of: $0).isOpen } as @convention(block) (NSWindow) -> Bool)
        replace(NSWindow.self, "isKeyWindow", { $0 === keyWindow } as @convention(block) (NSWindow) -> Bool)
        replace(NSWindow.self, "isMainWindow", { $0 === keyWindow } as @convention(block) (NSWindow) -> Bool)
        replace(NSWindow.self, "occlusionState", { _ in 1 << 1 } as @convention(block) (NSWindow) -> UInt)
        replace(NSWindow.self, "screen", { _ in NSScreen.main } as @convention(block) (NSWindow) -> NSScreen?)
        replace(NSWindow.self, "backingScaleFactor", { _ in Sim.shared.scale > 1 ? 2 : 1 } as @convention(block) (NSWindow) -> CGFloat)
        replace(NSScreen.self, "backingScaleFactor", { _ in Sim.shared.scale > 1 ? 2 : 1 } as @convention(block) (NSScreen) -> CGFloat)
        replace(NSWindow.self, "alphaValue", { CGFloat(state(of: $0).opacity) } as @convention(block) (NSWindow) -> CGFloat)
        replace(NSWindow.self, "setAlphaValue:", { fade($0, to: $1, for: 0, nil) } as @convention(block) (NSWindow, CGFloat) -> Void)
        class_replaceMethod(NSWindow.self, NSSelectorFromString("animator"), imp_implementationWithBlock(
            { WindowAnimator($0) } as @convention(block) (NSWindow) -> AnyObject), "@@:")

        replace(NSApplication.self, "isActive", { _ in true } as @convention(block) (NSApplication) -> Bool)
        replace(NSApplication.self, "activateIgnoringOtherApps:", { _, _ in } as @convention(block) (NSApplication, Bool) -> Void)
        replace(NSApplication.self, "keyWindow", { _ in keyWindow } as @convention(block) (NSApplication) -> NSWindow?)
        replace(NSCursor.self, "set", { cursor = $0 } as @convention(block) (NSCursor) -> Void)
        let cursors: AnyClass = object_getClass(NSCursor.self)!
        replace(cursors, "hide", { _ in isPointerHidden = true } as @convention(block) (AnyObject) -> Void)
        replace(cursors, "unhide", { _ in isPointerHidden = false } as @convention(block) (AnyObject) -> Void)
        replace(NSEvent.self, "window", { _ in eventWindow } as @convention(block) (NSEvent) -> NSWindow?)
        let events: AnyClass = object_getClass(NSEvent.self)!
        replace(events, "mouseLocation", { _ in bottomLeft(Sim.shared.pointer) } as @convention(block) (AnyObject) -> CGPoint)
        replace(events, "pressedMouseButtons", { _ in Sim.shared.isButtonDown ? 1 : 0 } as @convention(block) (AnyObject) -> Int)
        replace(events, "addLocalMonitorForEventsMatchingMask:handler:", { _, mask, handler in
            let token = NSObject()
            monitors.append((token, NSEvent.EventTypeMask(rawValue: mask), handler))
            return token
        } as @convention(block) (AnyObject, UInt64, @escaping @convention(block) (NSEvent) -> NSEvent?) -> AnyObject?)
        replace(events, "addGlobalMonitorForEventsMatchingMask:handler:", { _, _, _ in NSObject() }
            as @convention(block) (AnyObject, UInt64, AnyObject) -> AnyObject?)
        replace(events, "removeMonitor:", { _, token in monitors.removeAll { $0.token === token } }
            as @convention(block) (AnyObject, AnyObject) -> Void)

        for type in [NSView.self, NSWindow.self, NSScreen.self] as [AnyClass] {
            replace(type, "displayLinkWithTarget:selector:", { _, target, action in FakeLink.make(target, action) }
                as @convention(block) (AnyObject, AnyObject, Selector) -> AnyObject)
        }
    }

    fileprivate static func fade(_ window: NSWindow, to opacity: CGFloat, for duration: Double, _ timing: CAMediaTimingFunction?) {
        let state = state(of: window)
        let old = state.layer.presentation()?.opacity ?? Float(state.opacity)
        state.opacity = opacity
        simAtOnce {
            state.layer.opacity = Float(opacity)
            state.layer.removeAnimation(forKey: "fade")
            guard duration > 0 else { return }
            let change = CABasicAnimation(keyPath: "opacity")
            change.fromValue = old
            change.toValue = opacity
            change.duration = duration
            change.timingFunction = timing
            state.layer.add(change, forKey: "fade")
        }
    }
}

/// For `window.animator().alphaValue`. Everything else happens at once.
private final class WindowAnimator: NSObject {
    private let window: NSWindow
    init(_ window: NSWindow) { self.window = window }

    @objc var alphaValue: CGFloat {
        get { window.alphaValue }
        set {
            MainActor.assumeIsolated {
                let context = NSAnimationContext.current
                FakeWindows.fade(window, to: newValue, for: context.duration, context.timingFunction)
            }
        }
    }
    override func forwardingTarget(for selector: Selector!) -> Any? { window }
}

/// A display link that ticks once for every frame of the video.
final class FakeLink: CADisplayLink {
    private struct Tick { let link: FakeLink; weak var target: AnyObject?; let action: Selector; var isRunning = false }
    private static var ticks: [Tick] = []

    static func make(_ target: AnyObject, _ action: Selector) -> AnyObject {
        // Apple's class has no way to make one without a screen. All that it does is replaced below.
        let link = class_createInstance(FakeLink.self, 0) as! FakeLink
        // Never let go of, because Apple's class would clean up what was never there.
        _ = Unmanaged.passRetained(link)
        ticks.append(Tick(link: link, target: target, action: action))
        return link
    }

    static func tickAll() {
        frames += 1
        for tick in ticks where tick.isRunning && !tick.link.isPaused {
            // One that wants fewer pictures than the screen shows leaves some out, at the same time as the others.
            guard frames % tick.link.every == 0 else { continue }
            // One can stop another.
            if ticks.contains(where: { $0.link === tick.link }) { _ = tick.target?.perform(tick.action, with: tick.link) }
        }
    }

    private static var frames = 0, rates: [ObjectIdentifier: CAFrameRateRange] = [:]
    private var every: Int { MainActor.assumeIsolated {
        preferredFrameRateRange.maximum > 0 ? max(Int((Sim.shared.fps / Double(preferredFrameRateRange.maximum)).rounded(.up)), 1) : 1
    } }
    private static var paused: Set<ObjectIdentifier> = []
    override var isPaused: Bool {
        get { Self.paused.contains(ObjectIdentifier(self)) }
        set { if newValue { Self.paused.insert(ObjectIdentifier(self)) } else { Self.paused.remove(ObjectIdentifier(self)) } }
    }
    override func add(to loop: RunLoop, forMode mode: RunLoop.Mode) {
        for index in Self.ticks.indices where Self.ticks[index].link === self { Self.ticks[index].isRunning = true }
    }
    override func remove(from loop: RunLoop, forMode mode: RunLoop.Mode) { invalidate() }
    override func invalidate() { Self.ticks.removeAll { $0.link === self } }
    override var timestamp: CFTimeInterval { CACurrentMediaTime() }
    override var targetTimestamp: CFTimeInterval { CACurrentMediaTime() + duration * Double(every) }
    override var duration: CFTimeInterval { MainActor.assumeIsolated { 1 / Sim.shared.fps } }
    override var preferredFrameRateRange: CAFrameRateRange {
        get { Self.rates[ObjectIdentifier(self)] ?? .default }
        set { Self.rates[ObjectIdentifier(self)] = newValue }
    }
}
