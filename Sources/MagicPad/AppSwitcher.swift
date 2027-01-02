import AppKit
import MagicPadCore

/// Brings one app after another to the front, those that were used last first, like Command-Tab.
///
/// macOS only lets apps with the Accessibility permission bring a single window to the front. So this is
/// about apps, and all windows of one come along. If the user turned on windows and allowed that, the finger can
/// also go through those of an app, see `AppWindows`.
///
/// The row stays from `begin` to `end`, while one finger after the other goes through it. Both and `go` are called on the
/// trackpad's thread, and never wait for macOS. If switching falls behind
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
        fileprivate let bundle: String?
        /// Only use this with the lock.
        fileprivate var hasQuit = false
        /// Its number for `setFront`, or nil if macOS doesn't tell.
        fileprivate let process: UInt64?

        fileprivate init(_ app: NSRunningApplication) {
            self.app = app
            id = app.processIdentifier
            name = app.localizedName ?? "Unknown App"
            isRegular = app.activationPolicy == .regular
            bundle = app.bundleIdentifier
            process = AppSwitcher.process(of: id)
        }
    }

    struct Entry {
        let app: App
        /// Whether none of its windows are on the screen: they are in another space, hidden or minimized.
        let isAway: Bool
    }

    /// The windows of an app that has several.
    struct Windows: Equatable {
        var all: [AppWindows.Window]
        /// The one in front, or the last one that the finger chose.
        var chosen: Int
    }

    /// Where the finger wants to go.
    private struct Target {
        var entry: Entry
        var window: AppWindows.Window?
    }

    /// How long a finger has to stay on an app that is away. Passing by it would change the space.
    private static let rest = 0.2
    /// How long macOS may take to report which app came to the front.
    private static let settlingTime = 1.0
    /// How long pictures of windows stay in memory after the last use.
    private static let memory = 60.0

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
    /// Counts the rows, to find out if something is still for the latest.
    private var touches = 0
    /// Where the finger is in it, or nil while it hasn't chosen anything.
    private var chosen: Int?
    /// What still has to come to the front.
    private var wanted: Target?
    /// Those of the apps that have several, as far as they are known. A finger that goes up right away gets those from
    /// before, because the apps can take a while to answer.
    private var windows: [pid_t: Windows] = [:]
    /// The apps to whose windows the finger went. Those stay as they are until `end`.
    private var visited: Set<pid_t> = []
    private var asksForWindows = false
    /// The window of each app that has only one.
    private var singles: [pid_t: AppWindows.Window] = [:]
    /// What was in each window last, small for the row and large for `WindowPreview`. They are there at once, and then new ones follow.
    private var pictures: [UInt32: CGImage] = [:], previews: [UInt32: CGImage] = [:]
    /// The windows that have been looked at for this row.
    private var pictured: Set<UInt32> = []
    /// Whether the windows are shown in the middle of the screen. Then nothing comes to the front before the key is let go.
    private var isPreviewing = false
    /// Whether the key was let go. From then on, no more pictures: on the beta of macOS 27.4, taking one of a window that just comes to the
    /// front can freeze the whole Mac, as the makers of AltTab found.
    private var isOver = true
    /// Called on the main thread when there is a new picture of a window.
    @MainActor var onPicture: ((UInt32, CGImage) -> Void)?
    /// The same for the large one.
    @MainActor var onPreview: ((UInt32, CGImage) -> Void)?
    /// Called on the main thread when an app has more or fewer windows than before.
    @MainActor var onWindowCount: (() -> Void)?
    /// Counts what was chosen, to find out if something is still the latest.
    private var turn = 0
    /// Those that came to the front because the finger passed by. They don't count as used.
    private var passed: Set<pid_t> = []
    private var icons: [pid_t: CGImage] = [:]
    private var isStarted = false

    /// macOS and the app itself have to answer, so this isn't done on the trackpad's or the main thread.
    private let queue = DispatchQueue(label: "MagicPad.apps", qos: .userInteractive)
    /// The app that came to the front last with this row. Only use this on `queue`.
    private var broughtUp: pid_t?
    /// Asks all apps for their windows at the same time, so that one that hangs doesn't hold up the others.
    /// Each app by itself, so that the one where the finger is doesn't wait for the others.
    private let picturing = DispatchQueue(label: "MagicPad.pictures", qos: .userInitiated, attributes: .concurrent)
    /// Those that the finger may go to next. Three at once take half as long as one after another, and more didn't help.
    private let ahead: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 3
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private let asking = DispatchQueue(label: "MagicPad.single-windows", qos: .userInteractive, attributes: .concurrent)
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
            readWindows(of: apps)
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

    /// Call this when the control opens. Finds out which apps there are, which takes a few milliseconds, and
    /// calls back from another thread, unless the finger has already moved.
    func begin(_ completion: @escaping @Sendable ([Entry]) -> Void) {
        let touch = lock.withLock {
            row = []
            visited = []
            pictured = []
            chosen = nil
            wanted = nil
            isOver = false
            touches += 1
            return touches
        }
        queue.async { [self] in broughtUp = nil }
        reading.async { [self] in
            readPlaces()
            let new = lock.withLock { () -> [Entry]? in
                guard touch == touches, row.isEmpty else { return nil }
                row = makeRow()
                return row
            }
            if let new { completion(new) }
            readWindows(of: lock.withLock { touch == touches ? row.map(\.app) : [] })
            // A picture can take longer than the finger. So the nearest ones come first, to both sides.
            let ids = lock.withLock { touch == touches ? row.map(\.app.id) : [] }
            let order = ids.indices.sorted { min($0, ids.count - $0) < min($1, ids.count - $1) }
            for index in order { ahead.addOperation { [self] in takePicture(of: ids[index], for: touch) } }
        }
    }

    // MARK: Windows of an app

    /// Whether the finger can go down to the windows of an app. Only works once the user has allowed it in macOS.
    var showsWindows: Bool {
        get { lock.withLock { asksForWindows } }
        set {
            let apps = lock.withLock { () -> [App] in
                asksForWindows = newValue
                return used
            }
            reading.async { [self] in readWindows(of: apps) }
        }
    }

    /// Call this after `readPlaces`, which says who has more than one.
    private func readWindows(of apps: [App]) {
        let isAllowed = lock.withLock { asksForWindows } && AppWindows.state.isUsable, shows = isAllowed && WindowPictures.isAllowed
        let (several, touch, isFewer) = lock.withLock { () -> ([App], Int, Bool) in
            let old = windows.count
            isPreviewing = shows
            guard isAllowed else {
                (windows, singles) = ([:], [:])
                (pictures, previews) = ([:], [:])
                return ([], touches, old > 0)
            }
            // For the preview, also those with one window.
            let several = apps.filter { places[$0.id]?.count ?? 0 > (shows ? 0 : 1) }
            for app in apps where !several.contains(where: { $0.id == app.id }) { (windows[app.id], singles[app.id]) = (nil, nil) }
            return (several, touches, windows.count < old)
        }
        if isFewer { reportWindowCount() }
        for app in several {
            let (hidden, front) = lock.withLock { (places[app.id]?.hidden ?? [], places[app.id]?.front) }
            let plain = front.map { AppWindows.plain($0, of: app.name) }
            asking.async { [self] in
                // An app that is too busy to answer still has those from before, but not one that the user hasn't allowed.
                let found = AppWindows.isAllowed(in: app.bundle) ? AppWindows.windows(of: app.id, name: app.name, hidden: hidden) : ([], 0)
                guard let (all, front) = found else { return }
                let isOther = lock.withLock {
                    guard touch == touches, !visited.contains(app.id), !app.hasQuit else { return false }
                    let old = windows[app.id]?.all ?? [], ids = Set(all.map(\.id))
                    for window in old where !ids.contains(window.id) { (pictures[window.id], previews[window.id]) = (nil, nil) }
                    windows[app.id] = all.count > 1 ? Windows(all: all, chosen: front) : nil
                    singles[app.id] = all.count > 1 ? nil : all.first ?? plain
                    return max(old.count, 1) != max(all.count, 1)
                }
                if isOther { reportWindowCount() }
                ahead.addOperation { [self] in takePicture(of: app.id, for: touch) }
            }
        }
    }

    /// 1 also means that it isn't known.
    func windowCount(of app: pid_t) -> Int { lock.withLock { windows[app]?.all.count ?? 1 } }

    private func reportWindowCount() {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.onWindowCount?() } }
    }

    // MARK: Pictures of windows

    func picture(of window: UInt32) -> CGImage? { lock.withLock { pictures[window] } }

    /// Whether the chosen window is shown in the middle of the screen. Without pictures, the apps themselves come to the front on the way.
    var hasPreviews: Bool { lock.withLock { isPreviewing } }
    func preview(of window: UInt32) -> CGImage? { lock.withLock { previews[window] } }

    /// The one that comes to the front with its app, or nil if that isn't known.
    func frontWindow(of app: pid_t) -> AppWindows.Window? { lock.withLock { frontOne(of: app) } }

    /// Only call this with the lock.
    private func frontOne(of app: pid_t) -> AppWindows.Window? {
        windows[app].flatMap { $0.all.indices.contains($0.chosen) ? $0.all[$0.chosen] : nil } ?? singles[app]
    }

    /// Only the front one of an app, ahead of the finger.
    private func takePicture(of app: pid_t, for touch: Int) {
        guard let window = lock.withLock({ row.contains { $0.app.id == app } ? frontOne(of: app) : nil }) else { return }
        take(window, for: touch)
    }

    /// Looks at a window, unless that was done for this row already.
    private func take(_ window: AppWindows.Window, for touch: Int) {
        guard WindowPictures.isAllowed, lock.withLock({ touch == touches && !isOver && pictured.insert(window.id).inserted }),
              let new = WindowPictures.pictures(of: window.id, fitting: WindowCard.size) else { return }
        lock.withLock { (pictures[window.id], previews[window.id]) = (new.small, new.large) }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                self.onPicture?(window.id, new.small)
                self.onPreview?(window.id, new.large)
            }
        }
    }

    /// Looks at the windows of an app in the row, once, the front one first. Doesn't wait.
    func takePictures(at index: Int) {
        let (all, touch) = lock.withLock { () -> ([AppWindows.Window], Int) in
            guard row.indices.contains(index), !isOver else { return ([], touches) }
            let app = row[index].app.id, front = frontOne(of: app)
            let all = [front].compactMap { $0 } + (windows[app]?.all.filter { $0.id != front?.id } ?? [])
            return (all.filter { !pictured.contains($0.id) }, touches)
        }
        guard !all.isEmpty else { return }
        picturing.async { [self] in
            // In between, the finger may already be somewhere else.
            for window in all { take(window, for: touch) }
        }
    }

    /// Those of an app in the row, if it has several.
    func windows(at index: Int) -> Windows? {
        lock.withLock { row.indices.contains(index) ? windows[row[index].app.id] : nil }
    }

    /// Goes to a window of an app in the row, and returns it.
    func go(toWindow window: Int, at index: Int) -> AppWindows.Window? {
        lock.withLock {
            guard row.indices.contains(index) else { return nil }
            let entry = row[index]
            guard let all = windows[entry.app.id]?.all, all.indices.contains(window) else { return nil }
            windows[entry.app.id]?.chosen = window
            chosen = index
            passed.insert(entry.app.id)
            visited.insert(entry.app.id)
            want(Target(entry: entry, window: all[window]))
            return all[window]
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
            app.id == front?.id ? nil : places[app.id].map { Entry(app: app, isAway: !$0.isOnScreen) }
        }
        // The one in front can be without a window, like Finder after a click on the desktop. Then what you see is
        // the app before it, so that one is the first.
        if let front, places[front.id]?.isOnScreen == true || row.count < 2 {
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
            // One in the Dock doesn't come out of it with its app.
            let front = isPreviewing ? frontOne(of: entry.app.id) : nil
            want(Target(entry: entry, window: front?.isMinimized == true ? front : nil))
            return entry
        }
    }

    /// Only call this with the lock.
    private func want(_ target: Target) {
        wanted = target
        turn += 1
        // Then `end` does it, once. What is on the screen stays as it is until then, and macOS may still be on its way to another space otherwise.
        guard !isPreviewing else { return }
        let turn = turn
        let isAway = target.entry.isAway || target.window?.isMinimized == true || target.window?.isElsewhere == true
        queue.asyncAfter(deadline: .now() + (isAway ? Self.rest : 0)) { [self] in
            switchToWanted { turn == self.turn }
        }
    }

    /// The control closed, and the user stays with the app that is chosen. Only now it counts as used.
    func end() {
        forgetPicturesLater()
        lock.withLock {
            isOver = true
            guard let index = chosen else { return }
            chosen = nil
            // Back where it started.
            if isPreviewing, index == 0, wanted?.window == nil { wanted = nil }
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

    /// Someone who uses Switch Apps again soon still sees them at once.
    private func forgetPicturesLater() {
        let touch = lock.withLock { touches }
        reading.asyncAfter(deadline: .now() + Self.memory) { [self] in
            lock.withLock { if touch == touches { (pictures, previews) = ([:], [:]) } }
        }
    }

    private func switchToWanted(if isLatest: () -> Bool) {
        let target = lock.withLock {
            guard isLatest() else { return nil as Target? }
            defer { wanted = nil }
            return wanted
        }
        guard let target else { return }
        let app = target.entry.app
        defer { broughtUp = app.id }
        guard let window = target.window else { return Self.bringToFront(target.entry) }
        AppWindows.restore(window)
        let isSpread = lock.withLock { windows[app.id]?.all.contains(where: \.isElsewhere) == true }
        if isSpread, Self.show(window, of: target.entry) { return }
        // From one window to the next, the app is already there.
        if broughtUp != app.id { Self.bringToFront(target.entry) }
        AppWindows.bringToFront(window)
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
    /// Only one of them.
    private static let singleOption: UInt32 = 0x200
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

    private typealias GetFront = @convention(c) (UnsafeMutablePointer<UInt64>) -> Int32
    private static let getFront: GetFront? = function("_SLPSGetFrontProcess", in: skyLight)
    /// How long an app needs to notice that it isn't in front any more, in microseconds.
    private static let stepBack: UInt32 = 30_000
    private static let attempts = 3

    /// Goes to this window of an app that has some in other spaces. With all of them, macOS would first go to the space of the one that was
    /// used last. False if nothing happened.
    private static func show(_ window: AppWindows.Window, of entry: Entry) -> Bool {
        guard var process = entry.app.process, let setFront, window.id != 0 else { return false }
        if entry.isAway, entry.app.app.isHidden { entry.app.app.unhide() }
        var front: UInt64 = 0
        if let getFront, getFront(&front) == 0, front == process {
            if AppWindows.bringToFront(window) { return true }
            // Only an app that isn't in front takes another window for its main one. So MagicPad is in front for a moment.
            if var own = Self.process(of: getpid()), setFront(&own, 0, singleOption) == 0 { usleep(stepBack) }
        }
        // An app that has done nothing for a while can miss the first time.
        for _ in 0..<attempts {
            AppWindows.makeMain(window, of: process)
            guard setFront(&process, window.id, singleOption) == 0 else { return false }
            if AppWindows.bringMainToFront(window, of: entry.app.id) { return true }
        }
        return AppWindows.bringToFront(window)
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

    private struct Place {
        var isOnScreen: Bool
        /// Also those that nobody ever sees.
        var count: Int
        /// The one in front of the others.
        var front: ListedWindow?
        /// Those that can't be seen now. Some of them may be in other spaces.
        var hidden: [ListedWindow] = []
    }

    /// Where the windows of each app are. Apps without any are not in here.
    private static func windows() -> [pid_t: Place] {
        var places: [pid_t: Place] = [:]
        var away: [pid_t: [UInt32]] = [:], counts: [pid_t: Int] = [:], hidden: [pid_t: [ListedWindow]] = [:]
        for window in list(.optionAll) {
            guard let owner = window[kCGWindowOwnerPID] as? pid_t, let id = window[kCGWindowNumber] as? UInt32
            else { continue }
            counts[owner, default: 0] += 1
            let isOnScreen = window[kCGWindowIsOnscreen] as? Bool == true
            if isOnScreen {
                if places[owner] == nil { places[owner] = Place(isOnScreen: true, count: 0) }
            } else {
                away[owner, default: []].append(id)
            }
            guard window[kCGWindowLayer] as? Int == 0, window[kCGWindowAlpha] as? Double ?? 1 > 0,
                  let size = (window[kCGWindowBounds] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) })?.size
            else { continue }
            let listed = ListedWindow(id: id, title: window[kCGWindowName] as? String ?? "", width: size.width, height: size.height)
            if !isOnScreen {
                hidden[owner, default: []].append(listed)
            } else if places[owner]?.front == nil, size.width >= 100, size.height >= 100 {
                places[owner]?.front = listed
            }
        }
        // Many apps have windows that nobody ever sees. Those are in no space.
        for (owner, ids) in away where places[owner] == nil {
            // If macOS doesn't tell, they may be somewhere.
            if Spaces.of(ids)?.isEmpty != true { places[owner] = Place(isOnScreen: false, count: 0) }
        }
        for (owner, count) in counts {
            places[owner]?.count = count
            places[owner]?.hidden = hidden[owner] ?? []
        }
        return places
    }

    /// Normal and floating windows, but no menus, popups and the like. MagicPad's own panels are no place to go to either:
    /// they have no title. The front one comes first, if it is only about
    /// those on the screen.
    private static func list(_ options: CGWindowListOption) -> [[CFString: Any]] {
        let all = CGWindowListCopyWindowInfo([options, .excludeDesktopElements], kCGNullWindowID)
        let own = getpid()
        return (all as? [[CFString: Any]] ?? []).filter {
            guard (0...8).contains($0[kCGWindowLayer] as? Int ?? -1) else { return false }
            return $0[kCGWindowOwnerPID] as? pid_t != own || ($0[kCGWindowName] as? String)?.isEmpty == false
        }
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
                readWindows(of: [app])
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
            AppWindows.forget(id)
            lock.withLock {
                used.first { $0.id == id }?.hasQuit = true
                used.removeAll { $0.id == id }
                icons[id] = nil
                windows[id]?.all.forEach { (pictures[$0.id], previews[$0.id]) = (nil, nil) }
                (windows[id], singles[id]) = (nil, nil)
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
