import AppKit
import MagicPadCore

/// The songs that Spotify plays next.
///
/// macOS doesn't tell anyone what comes next in Spotify. But Spotify has a small program of its own inside its app,
/// `spotify_cli`, that talks to the app while it is open. It can read the queue and change it. It isn't documented, so an update of Spotify
/// could take it away. Then only this control stops working.
///
/// An answer takes a moment, so the queue is read whenever another song starts, and once more when a finger comes down. The finger goes
/// through what is known by then.
final class SongQueue: @unchecked Sendable {
    static let shared = SongQueue()
    private static let app = "com.spotify.client"

    /// Any app can call itself Spotify. This is the team that Apple has given Spotify a certificate for, and its program says so too.
    private static let rule = "anchor apple generic and certificate leaf[subject.OU] = \"2FNC3A47ZF\" and identifier \"spotify_cli\""

    private enum Problem { case closed, old, foreign, silent, empty }

    private let lock = NSLock()
    /// What the user sees: already with the last change, also while Spotify is still busy with it.
    private var shown: SongList?
    /// What Spotify said last, and when.
    private var said: (list: SongList, time: Double)?
    private var problem = Problem.closed
    /// Counts the changes, to find out if an answer is from before one.
    private var changes = 0
    private var isReading = false
    private var plays = false
    private var isStarted = false

    /// One command at a time.
    private let queue = DispatchQueue(label: "MagicPad.queue", qos: .userInteractive)

    /// Called on the main thread when Spotify didn't do what it was told.
    @MainActor var onFailure: ((Readout) -> Void)?

    // MARK: Keeping track

    @MainActor
    func start() {
        guard !lock.withLock({ isStarted }) else { return }
        lock.withLock { isStarted = true }
        // Spotify says this to anyone, for every song and every pause.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(playerChanged), name: Notification.Name(Self.app + ".PlaybackStateChanged"), object: nil,
            suspensionBehavior: .deliverImmediately)
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(appStarted), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(appQuit), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        read()
        queue.async { [self] in
            guard let answer = run(["now-playing", "--format", "json"]), let text = String(data: answer, encoding: .utf8) else { return }
            lock.withLock { plays = text.replacingOccurrences(of: " ", with: "").contains("\"is_playing\":true") }
        }
    }

    @MainActor
    func stop() {
        guard lock.withLock({ isStarted }) else { return }
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        lock.withLock {
            isStarted = false
            shown = nil
            said = nil
        }
    }

    @objc private func playerChanged(_ note: Notification) {
        let state = note.userInfo?["Player State"] as? String
        lock.withLock {
            if let state { plays = state == "Playing" }
            // Another song may be playing, so the places in the queue aren't the same any more.
            said = nil
        }
        // The queue follows a moment later.
        read(after: 0.4)
    }

    @objc private func appStarted(_ note: Notification) {
        guard Self.isSpotify(note) else { return }
        // It takes a while until it answers.
        for delay in [3.0, 8, 20] { read(after: delay) }
    }

    @objc private func appQuit(_ note: Notification) {
        guard Self.isSpotify(note) else { return }
        lock.withLock {
            shown = nil
            said = nil
            problem = .closed
        }
    }

    private static func isSpotify(_ note: Notification) -> Bool {
        (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == app
    }

    // MARK: For a finger

    /// What is playing and what comes next, as far as it is known.
    var list: SongList? { lock.withLock { shown } }
    var isPlaying: Bool { lock.withLock { plays } }
    /// Whether an answer is still to come.
    var isAsking: Bool { lock.withLock { isReading && shown == nil } }

    /// Call this when a finger comes down.
    func begin() { read() }

    /// Why there is nothing to go through.
    var missing: Readout {
        switch lock.withLock({ problem }) {
        case .closed: return Readout(symbol: "music.note.list", text: "Spotify Isn't Open")
        case .old: return Readout(symbol: "music.note.list", text: "Spotify Needs an Update")
        case .foreign: return Readout(symbol: "exclamationmark.shield", text: "Not the Real Spotify")
        case .silent: return Readout(symbol: "music.note.list", text: "No Answer from Spotify")
        case .empty: return Readout(symbol: "music.note.list", text: "Nothing Up Next")
        }
    }

    /// Does what the finger did to a list. It may have changed since, so this finds the same songs in the one there is now.
    func perform(_ action: ListAction, on seen: SongList) {
        let began = ProcessInfo.processInfo.systemUptime
        lock.withLock {
            shown = seen.after(action)
            changes += 1
        }
        queue.async { [self] in
            // The one from when the finger came down is new enough.
            var now = lock.withLock { said.flatMap { began - $0.time < 2 ? $0.list : nil } }
            if now == nil { now = ask() }
            var isDone = false
            if let now, let commands = seen.commands(for: action, now: now) { isDone = commands.allSatisfy { run($0) != nil } }
            lock.withLock {
                changes += 1
                said = nil
            }
            // Spotify needs a moment to go to the next song.
            read(after: isDone ? 0.5 : 0)
            guard !isDone else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.onFailure?(Readout(symbol: "exclamationmark.triangle", text: "Spotify Didn't Do It")) }
            }
        }
    }

    // MARK: Asking Spotify

    private func read(after delay: Double = 0) {
        if delay == 0 { lock.withLock { isReading = true } }
        queue.asyncAfter(deadline: .now() + delay) { [self] in
            guard lock.withLock({ isStarted }) else { return }
            let before = lock.withLock { changes }
            let new = ask()
            let songs = lock.withLock { () -> [SongList.Song] in
                isReading = false
                guard before == changes else { return [] }
                shown = new
                return new?.songs ?? []
            }
            // Those that are there when the list opens.
            SongCovers.shared.want(songs.prefix(12).map(\.uri))
        }
    }

    /// Only call this on the queue.
    private func ask() -> SongList? {
        let time = ProcessInfo.processInfo.systemUptime
        guard let tool = tool() else { return nil }
        guard let answer = run(["queue", "--format", "json"], with: tool) else { return nil }
        guard let list = SongList(json: answer) else {
            lock.withLock { problem = .silent }
            return nil
        }
        lock.withLock {
            said = (list, time)
            problem = .empty
        }
        return list
    }

    /// Nil if Spotify isn't open, or is too old to have it.
    private func tool() -> URL? {
        #if DEV_BUILD
        // The test Mac has no Spotify. A script stands for it there.
        if let path = UserDefaults.standard.string(forKey: "spotifyTool") { return URL(fileURLWithPath: path) }
        #endif
        let place = NSRunningApplication.runningApplications(withBundleIdentifier: Self.app).first?.bundleURL
        let tool = place?.appendingPathComponent("Contents/MacOS/spotify_cli")
        let isThere = tool.map { FileManager.default.isExecutableFile(atPath: $0.path) } ?? false
        if !isThere { lock.withLock { problem = place == nil ? .closed : .old } }
        return isThere ? tool : nil
    }

    private func run(_ words: [String]) -> Data? { tool().flatMap { run(words, with: $0) } }

    /// What it prints, or nil if it fails or takes far too long. Only call this on the queue.
    private func run(_ words: [String], with tool: URL) -> Data? {
        var rule: String? = Self.rule
        #if DEV_BUILD
        if UserDefaults.standard.string(forKey: "spotifyTool") != nil, !UserDefaults.standard.bool(forKey: "checksSpotify") { rule = nil }
        #endif
        var new = Problem.silent
        do {
            if let answer = try Program.output(of: tool.path, words, limit: 5, rule: rule) { return answer }
        } catch {
            if case Program.Failure.otherSignature = error { new = .foreign }
        }
        lock.withLock { problem = new }
        return nil
    }
}
