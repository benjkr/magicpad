import AppKit
import MagicPadCore

/// Brings one app after another to the front, those that were used last first, like Command-Tab.
///
/// macOS only lets apps with the Accessibility permission bring a single window to the front. So this is
/// about apps, and all windows of one come along.
///
/// `begin`, `go` and `end` are called on the trackpad's thread, and never wait for macOS. If switching falls behind
/// the finger, it skips to the app where the finger is now.
final class AppSwitcher: @unchecked Sendable {
    static let shared = AppSwitcher()

    /// What is needed of an app while a finger moves. Asking macOS for it each time takes too long.
    final class App: @unchecked Sendable {
        let app: NSRunningApplication
        let id: pid_t
        let name: String
        /// Whether it is a normal app, with an icon in the Dock.
        fileprivate let isRegular: Bool
        /// Only use this with the lock.
        fileprivate var hasQuit = false
        /// Its number for `setFront`, or nil if macOS doesn't tell.
        fileprivate let process: UInt64?

        fileprivate init(_ app: NSRunningApplication) {
            self.app = app
            id = app.processIdentifier
            name = app.localizedName ?? "Unknown App"
            isRegular = app.activationPolicy == .regular
            process = AppSwitcher.process(of: id)
        }
    }

    struct Entry {
        let app: App
        /// Whether none of its windows are on the screen: they are in another space, hidden or minimized.
        let isAway: Bool
    }

    /// How long a finger has to stay on an app that is away. Passing by it would change the space.
    private static let rest = 0.2
    /// How long macOS may take to report which app came to the front.
    private static let settlingTime = 1.0

    private let lock = NSLock()
    /// Those that were used, the last one first. All of them are normal apps, with an icon in the Dock.
    private var used: [App] = []
    /// Everything else that was running at some point. Asking what kind of app something is takes over a
    /// millisecond, so that is only done once.
    private var ignored: Set<pid_t> = []
    private var front: App?
    /// What the finger goes through. The first one is where the user was when it came down. Empty until that is known.
    private var row: [Entry] = []
    /// Where the windows of each app were when macOS was last asked.
    private var places: [pid_t: Place] = [:]
    /// Counts the fingers that came down, to find out if a row is still for the latest.
    private var touches = 0
    /// Where the finger is in it, or nil while it hasn't chosen anything.
    private var chosen: Int?
    /// The app that still has to come to the front.
    private var wanted: Entry?
    /// Counts what was chosen, to find out if something is still the latest.
    private var turn = 0
    /// Those that came to the front because the finger passed by. They don't count as used.
    private var passed: Set<pid_t> = []
    private var icons: [pid_t: CGImage] = [:]
    private var isStarted = false

    /// macOS and the app itself have to answer, so this isn't done on the trackpad's or the main thread.
    private let queue = DispatchQueue(label: "MagicPad.apps", qos: .userInteractive)
    /// Reads windows and icons. While an app is starting, macOS can take a few hundred milliseconds to answer.
    private let reading = DispatchQueue(label: "MagicPad.windows", qos: .userInteractive)
    /// Keeps track of which apps are used, so that this never waits for the other two. Even the number of an
    /// `NSRunningApplication` comes from another process, so that isn't asked on the main thread either.
    private let tracking = DispatchQueue(label: "MagicPad.usage", qos: .userInteractive)

    /// Starts to keep track of which apps are used.
    @MainActor
    func start() {
        guard !isStarted else { return }
        isStarted = true
        let apps = Self.byWindows(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }).map(App.init)
        let first = NSWorkspace.shared.frontmostApplication
        lock.withLock { used = apps }
        let app = first.map(known)
        lock.withLock { front = app }
        observe(NSWorkspace.didActivateApplicationNotification) { $0.activated($1) }
        observe(NSWorkspace.didTerminateApplicationNotification) { $0.quit($1) }
        reading.async { [self] in
            // The first time takes longest.
            readPlaces()
            apps.forEach { loadIcon(of: $0) }
        }
    }

    // MARK: Going through them

    /// The apps the finger goes through. The first one is where the user was when it came down.
    var entries: [Entry] { lock.withLock { row } }

    /// How many apps there are, with the one where the user is, or 0 if that was never known. Call this when the
    /// finger moves. If macOS is so busy that it still hasn't answered, for example because an app is starting, this
    /// goes by what was there before. Otherwise a quick slide would be over before anything happens.
    var count: Int {
        lock.withLock {
            if row.isEmpty, !places.isEmpty { row = makeRow() }
            return row.count
        }
    }

    /// Call this when a finger comes down. Finds out which apps there are, which takes a few milliseconds, and
    /// calls back from another thread, unless the finger has already moved.
    func begin(_ completion: @escaping @Sendable ([Entry]) -> Void) {
        let touch = lock.withLock {
            row = []
            chosen = nil
            touches += 1
            return touches
        }
        reading.async { [self] in
            readPlaces()
            let new = lock.withLock { () -> [Entry]? in
                guard touch == touches, row.isEmpty else { return nil }
                row = makeRow()
                return row
            }
            if let new { completion(new) }
        }
    }

    private func readPlaces() {
        let windows = Self.windows()
        addUnused(windows.keys)
        lock.withLock { places = windows }
    }

    /// Some may have started in the background and were never used.
    private func addUnused(_ ids: Dictionary<pid_t, Place>.Keys) {
        let new = lock.withLock {
            let known = Set(used.map(\.id))
            return ids.filter { !known.contains($0) && !ignored.contains($0) }
        }
        for id in new {
            let app = NSRunningApplication(processIdentifier: id).map(App.init).flatMap { $0.isRegular ? $0 : nil }
            lock.withLock {
                if let app {
                    if !used.contains(where: { $0.id == id }) { used.append(app) }
                } else {
                    ignored.insert(id)
                }
            }
            if let app { loadIcon(of: app) }
        }
    }

    /// Only call this with the lock.
    private func makeRow() -> [Entry] {
        var row = used.compactMap { app in
            app.id == front?.id ? nil : places[app.id].map { Entry(app: app, isAway: $0 == .away) }
        }
        // The one in front can be without a window, like Finder after a click on the desktop. Then what you see is
        // the app before it, so that one is the first.
        if let front, places[front.id] == .onScreen || row.count < 2 {
            row.insert(Entry(app: front, isAway: false), at: 0)
        }
        return row
    }

    /// Returns which app that is.
    func go(to index: Int) -> Entry? {
        lock.withLock {
            guard row.indices.contains(index) else { return nil }
            chosen = index
            let entry = row[index]
            passed.insert(entry.app.id)
            wanted = entry
            turn += 1
            let turn = turn
            queue.asyncAfter(deadline: .now() + (entry.isAway ? Self.rest : 0)) { [self] in
                switchToWanted { turn == self.turn }
            }
            return entry
        }
    }

    /// The finger lifted, and stays with the app where it is.
    func end() {
        lock.withLock {
            guard let index = chosen else { return }
            chosen = nil
            front = row[index].app
            moveToFront(row[index].app)
            queue.async { [self] in switchToWanted { true } }
            turn += 1
            let turn = turn
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.settlingTime) {
                MainActor.assumeIsolated { self.settle(after: turn) }
            }
        }
    }

    private func switchToWanted(if isLatest: () -> Bool) {
        let entry = lock.withLock {
            guard isLatest() else { return nil as Entry? }
            defer { wanted = nil }
            return wanted
        }
        if let entry { Self.bringToFront(entry) }
    }

    /// By now, macOS has reported everything. In case it went another way, this goes by what is in front.
    @MainActor
    private func settle(after turn: Int) {
        let app = NSWorkspace.shared.frontmostApplication
        tracking.async { [self] in
            let app = app.map(known)
            lock.withLock {
                guard turn == self.turn, chosen == nil else { return }
                passed = []
                front = app
                app.map(moveToFront)
            }
        }
    }

    // MARK: Bringing an app to the front

    private typealias GetProcess = @convention(c) (pid_t, UnsafeMutablePointer<UInt64>) -> Int32
    private typealias SetFront = @convention(c) (UnsafeMutablePointer<UInt64>, UInt32, UInt32) -> Int32
    /// All of its windows, and because the user wants it.
    private static let frontOptions: UInt32 = 0x100 | 0x200
    private static let skyLight = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
    private static let getProcess: GetProcess? = function(
        "GetProcessForPID", in: "/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices")
    private static let setFront: SetFront? = function("_SLPSSetFrontProcessWithOptions", in: skyLight)

    /// Asking politely with `activate` also works in the background. But now and then, the previous app
    /// came back to the front right after. The private function has not done that.
    private static func bringToFront(_ entry: Entry) {
        // Hidden apps have no windows on the screen. Asking takes a while, so the others aren't asked.
        if entry.isAway, entry.app.app.isHidden { entry.app.app.unhide() }
        if var process = entry.app.process, let setFront, setFront(&process, 0, frontOptions) == 0 { return }
        entry.app.app.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
    }

    private static func process(of id: pid_t) -> UInt64? {
        var process: UInt64 = 0
        guard let getProcess, getProcess(id, &process) == 0 else { return nil }
        return process
    }

    private static func function<Function>(_ name: String, in library: String) -> Function? {
        guard let library = dlopen(library, RTLD_NOW), let address = dlsym(library, name) else { return nil }
        return unsafeBitCast(address, to: Function.self)
    }

    // MARK: Windows

    private enum Place { case onScreen, away }

    private typealias Connection = @convention(c) () -> Int32
    private typealias CopySpaces = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private static let connection: Connection? = function("SLSMainConnectionID", in: skyLight)
    private static let copySpaces: CopySpaces? = function("SLSCopySpacesForWindows", in: skyLight)
    private static let allSpaces: Int32 = 7

    /// Where the windows of each app are. Apps without any are not in here.
    private static func windows() -> [pid_t: Place] {
        var places: [pid_t: Place] = [:]
        var away: [pid_t: [UInt32]] = [:]
        for window in list(.optionAll) {
            guard let owner = window[kCGWindowOwnerPID] as? pid_t, let id = window[kCGWindowNumber] as? UInt32
            else { continue }
            if window[kCGWindowIsOnscreen] as? Bool == true { places[owner] = .onScreen } else { away[owner, default: []].append(id) }
        }
        // Many apps have windows that nobody ever sees. Those are in no space.
        for (owner, ids) in away where places[owner] == nil {
            guard let connection, let copySpaces else {
                places[owner] = .away
                continue
            }
            let spaces = copySpaces(connection(), allSpaces, ids as CFArray)?.takeRetainedValue()
            if let spaces, CFArrayGetCount(spaces) > 0 { places[owner] = .away }
        }
        return places
    }

    /// Normal and floating windows, but no menus, popups and the like. The front one comes first, if it is only about
    /// those on the screen.
    private static func list(_ options: CGWindowListOption) -> [[CFString: Any]] {
        let all = CGWindowListCopyWindowInfo([options, .excludeDesktopElements], kCGNullWindowID)
        return (all as? [[CFString: Any]] ?? []).filter { (0...8).contains($0[kCGWindowLayer] as? Int ?? -1) }
    }

    /// Which app was used when isn't known at first. But the windows of the last one are in front.
    @MainActor
    private static func byWindows(_ apps: [NSRunningApplication]) -> [NSRunningApplication] {
        var order: [pid_t] = NSWorkspace.shared.frontmostApplication.map { [$0.processIdentifier] } ?? []
        order += list(.optionOnScreenOnly).compactMap { $0[kCGWindowOwnerPID] as? pid_t }
        let places = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        func place(_ app: NSRunningApplication) -> Int { places[app.processIdentifier] ?? .max }
        return apps.sorted { place($0) < place($1) }
    }

    // MARK: Icons

    static let iconSize = 64.0

    /// At once if it was loaded before, which it normally was.
    func icon(of app: App) -> CGImage? {
        lock.withLock { icons[app.id] } ?? loadIcon(of: app)
    }

    /// Reading and drawing one takes a while, so this is done ahead of time, in twice the size for Retina screens.
    @discardableResult
    private func loadIcon(of app: App) -> CGImage? {
        if let icon = lock.withLock({ icons[app.id] }) { return icon }
        var frame = CGRect(x: 0, y: 0, width: Self.iconSize * 2, height: Self.iconSize * 2)
        guard let image = app.app.icon?.cgImage(forProposedRect: &frame, context: nil, hints: nil) else { return nil }
        lock.withLock { icons[app.id] = image }
        return image
    }

    // MARK: Keeping track

    private func activated(_ app: NSRunningApplication) {
        // The finger decides what is in front, and reports about it come late.
        guard lock.withLock({ chosen == nil }) else { return }
        tracking.async { [self] in
            let app = known(app)
            let isUsed = lock.withLock {
                guard chosen == nil, !passed.contains(app.id) else { return false }
                front = app
                moveToFront(app)
                return true
            }
            guard isUsed else { return }
            reading.async { [self] in
                loadIcon(of: app)
                readPlaces()
            }
        }
    }

    private func known(_ app: NSRunningApplication) -> App {
        let id = app.processIdentifier
        return lock.withLock { used.first { $0.id == id } } ?? App(app)
    }

    /// Only call this with the lock.
    private func moveToFront(_ app: App) {
        let old = used.firstIndex { $0.id == app.id }
        guard old != nil || app.isRegular && !app.hasQuit else { return }
        ignored.remove(app.id)
        if let old { used.remove(at: old) }
        used.insert(app, at: 0)
    }

    private func quit(_ app: NSRunningApplication) {
        tracking.async { [self] in
            let id = app.processIdentifier
            lock.withLock {
                used.first { $0.id == id }?.hasQuit = true
                used.removeAll { $0.id == id }
                icons[id] = nil
                // Another one can get the same number later.
                ignored.remove(id)
                if front?.id == id { front = nil }
            }
        }
    }

    @MainActor
    private func observe(_ name: Notification.Name, _ handler: @escaping (AppSwitcher, NSRunningApplication) -> Void) {
        NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] in
            guard let app = $0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            if let self { handler(self, app) }
        }
    }
}
