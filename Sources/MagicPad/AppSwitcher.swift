import AppKit
import MagicPadCore

/// Goes back and forth between the apps that were used last, like Command-Tab.
@MainActor
final class AppSwitcher {
    static let shared = AppSwitcher()

    /// How long after a swipe the next one still continues from there.
    private static let pause = 1.5

    /// The one that was used last comes first. While swiping, this stays as it is.
    private var apps: [NSRunningApplication] = []
    private var isStarted = false

    /// Where the swipes have got to in `apps`, or nil if there was no swipe in the last moment.
    private var place: Int?
    /// The apps that swipes are bringing to the front. macOS reports that a little later.
    private var awaited: Set<pid_t> = []
    private var settling: DispatchWorkItem?

    /// Starts to keep track of which apps are used.
    func start() {
        guard !isStarted else { return }
        isStarted = true
        apps = Self.byWindows(running)
        observe(NSWorkspace.didActivateApplicationNotification) { $0.activated($1) }
        observe(NSWorkspace.didTerminateApplicationNotification) { $0.quit($1) }
    }

    func go(_ skip: Skip, _ completion: @escaping @MainActor (Readout?) -> Void) {
        start()
        if place == nil {
            // Those that started in the background and were never used come last.
            apps = apps.filter { !$0.isTerminated }
            apps += running.filter { !apps.contains($0) }
        }
        guard !apps.isEmpty else { return completion(nil) }
        // MagicPad's own window can be in front. Then the app behind it is the next one.
        let isInFront = apps[0] == NSWorkspace.shared.frontmostApplication
        let old = place ?? (isInFront ? 0 : skip == .next ? -1 : 0)
        let new = (old + (skip == .next ? 1 : -1) + apps.count) % apps.count
        let app = apps[new]
        place = new
        awaited.insert(app.processIdentifier)
        bringToFront(app)
        completion(Readout(symbol: "macwindow", text: app.localizedName ?? "Unknown App"))

        settling?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.settle() } }
        settling = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pause, execute: work)
    }

    // MARK: Bringing an app to the front

    private typealias GetProcess = @convention(c) (pid_t, UnsafeMutablePointer<UInt64>) -> Int32
    private typealias SetFront = @convention(c) (UnsafeMutablePointer<UInt64>, UInt32, UInt64) -> Int32
    /// All of its windows, and because the user wants it.
    nonisolated private static let frontOptions: UInt64 = 0x100 | 0x200
    nonisolated private static let getProcess: GetProcess? = function(
        "GetProcessForPID", in: "/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices")
    nonisolated private static let setFront: SetFront? = function(
        "_SLPSSetFrontProcessWithOptions", in: "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight")

    /// macOS and the app itself have to answer, so this isn't done on the main thread.
    nonisolated private static let queue = DispatchQueue(label: "MagicPad.apps", qos: .userInteractive)

    /// Asking politely with `activate` also works in the background. But now and then, the previous app
    /// came back to the front right after. The private function has not done that.
    private func bringToFront(_ app: NSRunningApplication) {
        Self.queue.async {
            if app.isHidden { app.unhide() }
            var process: UInt64 = 0
            if let getProcess = Self.getProcess, let setFront = Self.setFront,
                getProcess(app.processIdentifier, &process) == 0,
                setFront(&process, 0, Self.frontOptions) == 0 { return }
            app.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
        }
    }

    nonisolated private static func function<Function>(_ name: String, in library: String) -> Function? {
        guard let library = dlopen(library, RTLD_NOW), let address = dlsym(library, name) else { return nil }
        return unsafeBitCast(address, to: Function.self)
    }

    // MARK: Keeping track

    private func activated(_ app: NSRunningApplication) {
        guard awaited.remove(app.processIdentifier) == nil else { return }
        // The user picked it in another way, which ends the swiping.
        settle()
        moveToFront(app)
    }

    /// The swipes are over, and the app they ended at is now the one that was used last.
    private func settle() {
        settling?.cancel()
        settling = nil
        place = nil
        awaited = []
        if let app = NSWorkspace.shared.frontmostApplication { moveToFront(app) }
    }

    private func moveToFront(_ app: NSRunningApplication) {
        guard app.activationPolicy == .regular, !app.isTerminated else { return }
        apps.removeAll { $0 == app }
        apps.insert(app, at: 0)
    }

    private func quit(_ app: NSRunningApplication) {
        guard let index = apps.firstIndex(of: app) else { return }
        apps.remove(at: index)
        guard let place else { return }
        if index == place { settle() } else if index < place { self.place = place - 1 }
    }

    private var running: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
    }

    /// Which app was used when isn't known at first. But the windows of the last one are in front.
    private static func byWindows(_ apps: [NSRunningApplication]) -> [NSRunningApplication] {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[CFString: Any]] ?? []
        var order: [pid_t] = NSWorkspace.shared.frontmostApplication.map { [$0.processIdentifier] } ?? []
        order += windows.filter { $0[kCGWindowLayer] as? Int == 0 }.compactMap { $0[kCGWindowOwnerPID] as? pid_t }
        let places = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        func place(_ app: NSRunningApplication) -> Int { places[app.processIdentifier] ?? .max }
        return apps.sorted { place($0) < place($1) }
    }

    private func observe(
        _ name: Notification.Name, _ handler: @escaping @MainActor (AppSwitcher, NSRunningApplication) -> Void
    ) {
        NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] in
            guard let app = $0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated {
                if let self { handler(self, app) }
            }
        }
    }
}
