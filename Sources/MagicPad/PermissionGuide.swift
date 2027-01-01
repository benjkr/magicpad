import AppKit
import MagicPadCore
import SwiftUI

/// The panel that offers the windows in Switch Apps, and helps to allow what they need in macOS.
///
/// It floats, also next to System Settings, and never takes the keyboard away from the app the user is in. macOS doesn't tell
/// when something was allowed, so it asks once a second, but only while it is open.
@MainActor
final class PermissionGuide {
    @MainActor
    fileprivate final class Model: ObservableObject {
        @Published var states: [Permission: PermissionState] = [:]
        @Published var choice: Bool?
        /// What the user is on the way to allow.
        @Published var asked: Permission?
        /// What the user wants to allow after answering the question that macOS is still asking.
        @Published var waiting: Permission?

        func state(of permission: Permission) -> PermissionState { states[permission] ?? .missing }
        var isReady: Bool { choice == true && state(of: .accessibility).isUsable }
    }

    enum Action { case allow(Permission), turnOn, restart, decline, done }

    /// How long the row of Switch Apps needs to go away.
    private static let pause = 0.8
    /// How long to wait for macOS's question. It takes up to 0.2 seconds on the test Mac.
    private static let patience = 0.6
    private static let margin: CGFloat = 16

    private let model = Model()
    private let checking = DispatchQueue(label: "MagicPad.permissions", qos: .utility)
    private var panel: NSPanel?
    private var timer: Timer?
    private var isChecking = false
    /// Whether it still has to make room for System Settings. Only once, so that it stays where the user puts it.
    private var makesRoom = false

    private var offer = WindowsOffer.saved {
        didSet {
            guard offer != oldValue else { return }
            WindowsOffer.saved = offer
            model.choice = offer.choice
            AppSwitcher.shared.showsWindows = offer.choice == true
            onChange?()
        }
    }

    init() {
        model.choice = offer.choice
        AppSwitcher.shared.showsWindows = offer.choice == true
        if WindowsOffer.comesBack(openAt: WindowsOffer.openAt, now: Date()) { check { $0.show() } }
        WindowsOffer.openAt = nil
    }

    private var isOpen: Bool { panel?.isVisible == true }
    /// What is on the screen, for `PerformanceRecorder`.
    var scene: String? { isOpen ? "Panel for permissions" : nil }
    /// Whether the user is on the way to System Settings, or there, or answers macOS's question. MagicPad's window shouldn't be in front then.
    private(set) var isInSettings = false {
        didSet { if isInSettings != oldValue { onChange?() } }
    }
    private var hasSeenSettings = false
    /// Called when one of these changed, or `badge`.
    var onChange: (() -> Void)?
    /// Whether the user turned them on, also if macOS doesn't allow them.
    var showsWindows: Bool { offer.choice == true }
    var badge: WindowsBadge? {
        // Not before macOS has answered once.
        guard !model.states.isEmpty else { return nil }
        return offer.badge(accessibility: model.state(of: .accessibility), screenRecording: model.state(of: .screenRecording))
    }

    /// Call this when MagicPad quits.
    func remember() { if isOpen { WindowsOffer.openAt = Date() } }

    // MARK: When it is there

    /// Turns the windows on or off, and opens the panel if they need something for that.
    func choose(_ isOn: Bool) {
        offer.choice = isOn
        guard isOn else { return close() }
        check { if $0.model.states.values.contains(where: { $0 != .allowed }) { $0.show() } }
    }

    /// Finds out what macOS allows now, for `badge`.
    func refresh() { if !isOpen { checkOnce() } }

    /// Someone has seen in the window what is missing, so there is no need to offer it once more.
    func wasExplained() { offer.wasSeen = true }

    /// Goes straight on to allowing what `badge` says is missing.
    func allowMissing() {
        guard let badge else { return }
        let permission = badge == .pictures ? Permission.screenRecording : .accessibility
        offer.choice = true
        show()
        // It may only need a restart, and then the panel has a button for that.
        if model.state(of: permission) != .afterRestart { perform(.allow(permission)) }
    }

    /// Call this when Switch Apps has closed. The panel comes up a moment later, unless something is
    /// going on then. In that case it comes after the next one.
    func switchAppsClosed(isBusy: @escaping @MainActor () -> Bool) {
        guard offer.mayComeUp, !isOpen else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pause) { [weak self] in
            MainActor.assumeIsolated {
                self?.check { guide in
                    guard !isBusy(), guide.offer.comesUp(
                        accessibility: guide.model.state(of: .accessibility),
                        screenRecording: guide.model.state(of: .screenRecording)) else { return }
                    guide.show()
                }
            }
        }
    }

    private func show() {
        guard !isOpen else { return }
        let panel = panel ?? makePanel()
        self.panel = panel
        offer.wasSeen = true
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let room = screen?.visibleFrame ?? .zero
        panel.setFrameOrigin(NSPoint(
            x: room.maxX - panel.frame.width - Self.margin, y: room.maxY - panel.frame.height - Self.margin))
        panel.alphaValue = 0
        // Not `showInEverySpace()`: that is above menus and notifications too, and this stays there for a while.
        panel.orderFrontRegardless()
        fade(to: 1)
        #if DEV_BUILD
        // Tells tests where it is, from the top left of the screen.
        print("guide \(panel.frame.minX) \((NSScreen.screens.first?.frame.maxY ?? 0) - panel.frame.maxY) \(panel.frame.width) \(panel.frame.height)")
        #endif
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func close() {
        timer?.invalidate()
        timer = nil
        model.asked = nil
        model.waiting = nil
        makesRoom = false
        isInSettings = false
        guard isOpen else { return }
        fade(to: 0) { [weak self] in
            guard let self, timer == nil else { return }
            panel?.orderOut(nil)
        }
    }

    private func fade(to opacity: CGFloat, then finish: @escaping @MainActor () -> Void = {}) {
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.2
            panel?.animator().alphaValue = opacity
        } completionHandler: { MainActor.assumeIsolated(finish) }
    }

    private func makePanel() -> NSPanel {
        let content = GuideHostingView(rootView: GuideView(model: model) { [weak self] in self?.perform($0) })
        let size = content.fittingSize
        content.sizingOptions = []
        let panel = GlassPanel(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true)
        panel.contentView = content
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.ignoresMouseEvents = false
        panel.liesOverEverything()
        // In every space, but below menus.
        panel.level = .floating
        return panel
    }

    // MARK: What is allowed

    /// Asks macOS in the background, and then does something with the answer.
    private func check(_ then: @escaping @MainActor (PermissionGuide) -> Void) {
        checking.async { [weak self] in
            let states = Dictionary(uniqueKeysWithValues: Permission.allCases.map { ($0, $0.state) })
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let couldPick = self.model.isReady
                    if self.model.states != states {
                        self.model.states = states
                        self.onChange?()
                    }
                    // Reads the windows right away, so that they are there for the next finger.
                    if !couldPick, self.model.isReady { AppSwitcher.shared.showsWindows = true }
                    then(self)
                }
            }
        }
    }

    private func tick() {
        makeRoom()
        if isInSettings {
            let isThere = Permission.settingsFrame != nil || Permission.isQuestionOpen
            if hasSeenSettings, !isThere { isInSettings = false }
            hasSeenSettings = isThere
        }
        if let next = model.waiting, !Permission.isQuestionOpen {
            model.waiting = nil
            ask(for: next)
        }
        checkOnce()
    }

    /// Behind, it skips instead of asking several times in a row.
    private func checkOnce() {
        guard !isChecking else { return }
        isChecking = true
        check { guide in
            guide.isChecking = false
            if let asked = guide.model.asked, [.allowed, .afterRestart].contains(guide.model.state(of: asked)) { guide.model.asked = nil }
        }
    }

    // MARK: Buttons

    private func perform(_ action: Action) {
        switch action {
        case .allow(let permission):
            offer.choice = true
            // A second question would cover the first.
            if Permission.isQuestionOpen { model.waiting = permission } else { ask(for: permission) }
        case .turnOn:
            offer.choice = true
            if model.states.values.allSatisfy({ $0 == .allowed }) { close() }
        case .restart: Permission.restart()
        case .decline:
            offer.decline()
            close()
        case .done: close()
        }
    }

    /// The first time, macOS may open a question of its own, which has a button to System Settings. Otherwise this goes to the
    /// right page itself. Both at once would cover each other.
    private func ask(for permission: Permission) {
        model.waiting = nil
        model.asked = permission
        makesRoom = true
        hasSeenSettings = false
        isInSettings = true
        permission.request()
        openSettings(for: permission, unlessAskedBy: ProcessInfo.processInfo.systemUptime + Self.patience)
    }

    private func openSettings(for permission: Permission, unlessAskedBy end: Double) {
        guard isOpen, model.asked == permission, !Permission.isQuestionOpen else { return }
        guard ProcessInfo.processInfo.systemUptime < end else { return permission.openSettings() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            MainActor.assumeIsolated { self?.openSettings(for: permission, unlessAskedBy: end) }
        }
    }

    /// Goes out of the way if System Settings opened behind it.
    private func makeRoom() {
        guard makesRoom, let panel, let screen = panel.screen, let first = NSScreen.screens.first, let found = Permission.settingsFrame
        else { return }
        makesRoom = false
        let settings = CGRect(x: found.minX, y: first.frame.maxY - found.maxY, width: found.width, height: found.height)
        let place = Box(panel.frame).moved(beside: Box(settings), on: Box(screen.visibleFrame))
        guard place != Box(panel.frame) else { return }
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.35
            $0.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(CGRect(x: place.x, y: place.y, width: place.width, height: place.height), display: true)
        }
    }
}

private extension Box {
    init(_ frame: CGRect) { self.init(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height) }
}

/// Lets the first click work while another app is in front, and the panel be dragged anywhere next to its buttons.
private final class GuideHostingView: NSHostingView<GuideView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }
}

private struct GuideView: View {
    @ObservedObject var model: PermissionGuide.Model
    let perform: (PermissionGuide.Action) -> Void
    private let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Pick a Window in Switch Apps").font(.headline)
                    // Always two lines, so that nothing jumps when the text changes.
                    Text(explanation)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2, reservesSpace: true)
                }
            }
            VStack(spacing: 0) {
                if Permission.needsOverride {
                    row(.accessibility, "App Control", "Needed to go to a window, only once", "macwindow.on.rectangle", .blue)
                } else {
                    row(.accessibility, "Accessibility", "Needed to go to a window", "accessibility", .blue)
                }
                Divider().padding(.leading, 52)
                row(.screenRecording, "Screen Recording", "Optional, for pictures of the windows", "record.circle", .red)
            }
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text(promise)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                if model.isReady {
                    button("Done", .done, isProminent: true)
                } else {
                    button("Not Now", .decline)
                    // It can already be allowed, for example from an earlier copy of MagicPad.
                    if model.state(of: .accessibility).isUsable { button("Turn On", .turnOn, isProminent: true) }
                }
            }
        }
        .padding(18)
        .frame(width: 392)
        // Behind everything and not around it: glass makes the colors on it lighter, and white on light blue is hard to read.
        .background { Color.clear.panelGlass(in: shape).overlay(GlassRim(shape: shape)) }
        .animation(.easeOut(duration: 0.25), value: model.isReady)
    }

    private var needsOverride: Bool { Permission.needsOverride && model.state(of: .accessibility) != .allowed }

    private var explanation: String {
        // macOS doesn't say which button is the right one, and its warning looks as if something was wrong.
        if needsOverride, model.asked == .accessibility {
            return "Click +, MagicPad and Override System Protections. Then OK five times, and Allow."
        }
        return model.isReady
            ? "It's ready. On an app with several windows, move your finger down to go to one of them."
            : "Move your finger down on an app to go to one of its windows. macOS needs your OK for this."
    }

    private var promise: String {
        needsOverride
            ? "macOS warns about everything an app could do with App Control. MagicPad only lists your windows and brings them to the front."
            : "Pictures of your windows stay on this Mac. They are only taken while you use Switch Apps, and never saved."
    }

    private func row(_ permission: Permission, _ name: String, _ reason: String, _ symbol: String, _ color: Color) -> some View {
        let state = model.state(of: permission)
        return HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(name).fontWeight(.medium)
                Text(hint(for: permission, state) ?? reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            switch state {
            case .missing, .someApps: button("Allow…", .allow(permission), isProminent: true)
            case .afterRestart: button("Restart", .restart, isProminent: true)
            case .allowed:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(.white, .green)
                    .accessibilityLabel("Allowed")
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
        .animation(.spring(response: 0.35, dampingFraction: 0.65), value: state)
    }

    private func hint(for permission: Permission, _ state: PermissionState) -> String? {
        switch state {
        case .allowed: return nil
        case .afterRestart: return "Allowed once MagicPad restarts"
        case .someApps: return "Only some apps. Remove it there first"
        case .missing:
            if model.waiting == permission { return "Answer the other question first" }
            guard model.asked == permission else { return nil }
            return permission == .accessibility && needsOverride
                ? "The red warning is normal for this" : "Turn on MagicPad in System Settings"
        }
    }

    private func button(_ title: String, _ action: PermissionGuide.Action, isProminent: Bool = false) -> some View {
        Button(title) { perform(action) }.buttonStyle(BubbleButton(isProminent: isProminent))
    }
}
