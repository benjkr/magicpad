import AppKit
import ApplicationServices
import MagicPadCore
import notify

/// What macOS has to allow for the windows in Switch Apps. Nothing here may be asked on the trackpad's thread.
enum Permission: String, CaseIterable, Sendable {
    /// Picking a window.
    case accessibility
    /// Pictures of the windows.
    case screenRecording

    /// Since macOS 27.3, Accessibility is only for things like screen readers. Everything else needs System & App Protection
    /// Override, which has no switch, but a red warning with five things to confirm.
    static var needsOverride: Bool {
        #if DEV_BUILD
        if UserDefaults.standard.bool(forKey: "needsOverride") { return true }
        #endif
        return AppWindows.needsOverride
    }

    /// Takes a few milliseconds, and longer for one that is only `afterRestart`, so better not on the main thread.
    var state: PermissionState {
        #if DEV_BUILD
        // Lets tests go on without a real permission: `defaults write <app> pretend "accessibility screenRecording:restart"`, or "none".
        // `accessibility:some` is for only some apps.
        if let words = UserDefaults.standard.string(forKey: "pretend")?.split(separator: " ") {
            return words.contains("\(rawValue)") ? .allowed : words.contains("\(rawValue):restart") ? .afterRestart
                : words.contains("\(rawValue):some") ? .someApps : .missing
        }
        #endif
        let known = heard
        guard known != .allowed, isMoreForNew(than: known) else { return known }
        // It may have heard just now.
        let now = heard
        return now == known ? .afterRestart : now
    }

    /// What macOS tells this MagicPad.
    private var heard: PermissionState {
        switch self {
        case .accessibility: return AppWindows.state
        case .screenRecording: return WindowPictures.isAllowed ? .allowed : .missing
        }
    }

    /// Makes macOS list MagicPad in System Settings. For the screen, macOS opens a question of its own the first time.
    func request() {
        Self.lock.withLock { _ = Self.requested.insert(self) }
        switch self {
        case .accessibility where Self.needsOverride: AppWindows.requestOverride()
        case .accessibility:
            // Merely trying to look at another app lists MagicPad. Apple's function for this always opens the question, whose
            // only use is a button to System Settings.
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
                ?? NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return }
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.25)
            var value: CFTypeRef?
            _ = AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value)
        case .screenRecording: CGRequestScreenCaptureAccess()
        }
    }

    /// The page with the switch for it. The one for Accessibility also leads to System & App Protection Override.
    @MainActor
    func openSettings() {
        let page = self == .accessibility ? "Privacy_Accessibility" : "Privacy_ScreenCapture"
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)")!)
    }

    // MARK: What a running MagicPad misses

    /// Followed by the name of a permission, and by `all` if it has to be for all apps.
    private static let checkOption = "--is-allowed"
    private static let lock = NSLock()
    /// Since this MagicPad started.
    private static var requested: Set<Permission> = []
    /// What a new one said last, what this one had heard then, and how often something had changed.
    private static var answers: [Permission: (isMore: Bool, known: PermissionState, changes: Int)] = [:]
    private static var changes = 0
    /// macOS posts this when the user has allowed or forbidden something, to any app.
    private static let news: Int32? = {
        var token: Int32 = 0
        return notify_register_check("com.apple.tcc.access.changed", &token) == UInt32(NOTIFY_STATUS_OK) ? token : nil
    }()

    /// A program that is running may not hear that it was just allowed: for the screen, and since macOS 27.3 also for other apps. A new
    /// one knows. Starting one takes a while, so this only asks again after a change, or while the user is on the way to allow it.
    private func isMoreForNew(than known: PermissionState) -> Bool {
        // Before, macOS always told a running one too.
        guard self != .accessibility || AppWindows.needsOverride else { return false }
        let (last, changes, isRequested) = Self.lock.withLock {
            var isNew: Int32 = 0
            if let news = Self.news, notify_check(news, &isNew) == UInt32(NOTIFY_STATUS_OK), isNew != 0 { Self.changes += 1 }
            return (Self.answers[self], Self.changes, Self.requested.contains(self))
        }
        if let last, !isRequested, last.known == known, last.changes == changes { return last.isMore }
        // It is on its own, so another program that someone put in its place only finds out about itself.
        guard let program = Bundle.main.executableURL else { return false }
        let isMore = (try? Program(program.path, [Self.checkOption, rawValue] + (known == .someApps ? ["all"] : [])).wait()) == true
        Self.lock.withLock { Self.answers[self] = (isMore, known, changes) }
        return isMore
    }

    /// For the copy that is only started to ask. Call this before anything else.
    static func answerIfAsked() {
        let words = CommandLine.arguments
        guard let place = words.firstIndex(of: checkOption) else { return }
        guard words.indices.contains(place + 1), let permission = Permission(rawValue: words[place + 1]) else { exit(1) }
        let state = permission.heard
        exit(state == .allowed || state == .someApps && !words.contains("all") ? 0 : 1)
    }

    // MARK: What is on the screen

    /// Whether one of macOS's own questions is open. A second one would cover it.
    static var isQuestionOpen: Bool { frames { $0[kCGWindowOwnerName as String] as? String == "universalAccessAuthWarn" }.first != nil }

    /// Where System Settings is, from the top left of the first screen.
    @MainActor
    static var settingsFrame: CGRect? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first else { return nil }
        let id = app.processIdentifier
        return frames { $0[kCGWindowOwnerPID as String] as? pid_t == id && $0[kCGWindowLayer as String] as? Int == 0 }.max { $0.height < $1.height }
    }

    private static func frames(where isWanted: ([String: Any]) -> Bool) -> [CGRect] {
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return all.filter(isWanted).compactMap {
            ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }
        }
    }

    // MARK: Old versions

    /// Up to 0.11.0, macOS gave what the user has allowed MagicPad to every version of it. Someone could so bring an old one that has a hole. Since
    /// then, a release says that only those from `PermissionsSince` on count. But macOS keeps the rule from when the user allowed it, so
    /// this makes it forget that once, and the user allows it again.
    static func forgetOldVersions() {
        let key = "permissionsSince", defaults = UserDefaults.standard
        guard let since = Sealed.permissionsSince, let name = Sealed.name, defaults.string(forKey: key) != since, Sealed.isRelease,
              (try? Program("/usr/bin/tccutil", ["reset", "All", name]).wait()) == true else { return }
        defaults.set(since, forKey: key)
    }

    // MARK: Restarting

    /// Quits, and opens this copy again as soon as it is gone.
    @MainActor
    static func restart() {
        let script = "while kill -0 \"$0\" 2>/dev/null; do sleep 0.1; done; open \"$1\""
        guard (try? Program("/bin/sh", ["-c", script, "\(getpid())", Bundle.main.bundlePath])) != nil else { return }
        NSApp.terminate(nil)
    }
}

/// Remembers what the user decided.
extension WindowsOffer {
    private static let choiceKey = "showsWindows", seenKey = "sawWindowsPanel", openKey = "windowsPanelOpenAt"

    static var saved: WindowsOffer {
        get {
            let defaults = UserDefaults.standard
            return WindowsOffer(choice: defaults.object(forKey: choiceKey) as? Bool, wasSeen: defaults.bool(forKey: seenKey))
        }
        set {
            UserDefaults.standard.set(newValue.choice, forKey: choiceKey)
            UserDefaults.standard.set(newValue.wasSeen, forKey: seenKey)
        }
    }

    /// When MagicPad quit with the panel open.
    static var openAt: Date? {
        get { UserDefaults.standard.object(forKey: openKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: openKey) }
    }
}
