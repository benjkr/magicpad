import AppKit
import CryptoKit
import MagicPadCore

/// Updates MagicPad from its releases on GitHub, which contain the finished app.
///
/// `install.sh` only takes one that is signed with our certificate. Its key isn't on GitHub, so not even someone who can publish a release
/// there can give the user another program. The hash finds a download that is damaged.
@MainActor
final class Updater {
    private struct Release: Decodable {
        let tag_name: String
        let html_url: URL
        /// The text of the release, with the hash of the download.
        let body: String
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    private static let repository = "benjkr/magicpad"
    private static let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("MagicPad-update", isDirectory: true)
    private static let log = folder.appendingPathComponent("update.log")

    /// Remembers across the restart which version is being installed.
    private static let pendingKey = "installingVersion"

    private let bubble: UpdateBubble
    private let notification = UpdateNotification()
    /// The newer version that was found, for the report if installing it fails.
    private var found: Version?
    private var current: Version? {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).flatMap(Version.init)
    }

    /// What the menu says: the bubble may be out of sight.
    var menuTitle: String {
        if case .working(_, let fraction) = bubble.state { return "Updating… \(Int(fraction * 100))%" }
        return "Check for Updates…"
    }

    init?(item: NSStatusItem) {
        guard let bubble = UpdateBubble(item: item) else { return nil }
        self.bubble = bubble
        // Left over from the update that installed this version.
        try? FileManager.default.removeItem(at: Self.folder)
        let pending = UserDefaults.standard.string(forKey: Self.pendingKey)
        UserDefaults.standard.removeObject(forKey: Self.pendingKey)
        if let current, pending == current.description {
            Task {
                // Without permission for notifications, the bubble says it.
                if await !notification.show(current) { bubble.show(.updated(current)) }
            }
        } else if let pending, let current {
            // `install.sh` has put this version back.
            found = Version(pending)
            let error = Failure("MagicPad \(pending) didn't start on this Mac, so \(current) is back.")
            bubble.show(.failed(error.localizedDescription, log: nil, report: report(on: error)))
        }
    }

    /// Looks for a newer version, or brings back the bubble if that is already going on.
    func check() {
        switch bubble.state {
        case .checking, .working: bubble.show(bubble.state)
        default: attempt(findUpdate)
        }
    }

    private func attempt(_ work: @escaping () async throws -> Void) {
        Task {
            do {
                try await work()
            } catch {
                UserDefaults.standard.removeObject(forKey: Self.pendingKey)
                let hasLog = FileManager.default.fileExists(atPath: Self.log.path)
                let report = report(on: error)
                bubble.show(.failed(error.localizedDescription, log: hasLog ? Self.log : nil, report: report))
            }
        }
    }

    /// Everything an agent needs to find the cause. Starts right away, so that it is ready by the
    /// time the button is clicked, and still about this update if another one is started.
    private func report(on error: Error) -> Task<String, Never> {
        var report = FailureReport(
            installed: current?.description, new: found?.description,
            step: bubble.step, error: error.localizedDescription, date: Date(), system: [],
            log: try? String(contentsOf: Self.log, encoding: .utf8), home: NSHomeDirectory())
        return Task {
            report.system = await SystemInfo.collect()
            return report.text
        }
    }

    private func findUpdate() async throws {
        try? FileManager.default.removeItem(at: Self.folder)
        found = nil
        bubble.show(.checking)
        guard let current else { throw Failure("This copy has no version number.") }
        guard let release = try await latestRelease(), let latest = Version(release.tag_name), latest > current else {
            bubble.show(.upToDate(current))
            return
        }
        found = latest
        bubble.show(.available(latest, current: current, notes: release.html_url) { [weak self] in
            guard let self else { return }
            attempt { try await self.install(release, latest) }
        })
    }

    // MARK: Steps

    /// Nil if there are no releases yet.
    private func latestRelease() async throws -> Release? {
        var url = URL(string: "https://api.github.com/repos/\(Self.repository)/releases/latest")!
        #if DEV_BUILD
        if let test = Self.testFolder { url = test.appendingPathComponent("latest.json") }
        #endif
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        let (data, response) = try await URLSession.shared.data(for: request)
        if (response as? HTTPURLResponse)?.statusCode == 404 { return nil }
        try Self.check(response)
        return try JSONDecoder().decode(Release.self, from: data)
    }

    private func install(_ release: Release, _ version: Version) async throws {
        let files = FileManager.default, target = Bundle.main.bundlePath
        // macOS starts an app that a browser has downloaded from a hidden place, where it can't be replaced.
        guard files.isWritableFile(atPath: (target as NSString).deletingLastPathComponent) else {
            throw Failure("Put MagicPad in Applications first, and open it from there.")
        }
        try? files.removeItem(at: Self.folder)
        try files.createDirectory(at: Self.folder, withIntermediateDirectories: true)

        bubble.show(.working("Downloading…", 0))
        var url = URL(string: "https://github.com/\(Self.repository)/releases/download/\(release.tag_name)/MagicPad.zip")!
        #if DEV_BUILD
        if let test = Self.testFolder { url = test.appendingPathComponent("MagicPad.zip") }
        #endif
        let archive = Self.folder.appendingPathComponent("MagicPad.zip")
        try await download(url, to: archive)

        bubble.update("Checking…", 0.8)  // Without bringing it back if it was closed.
        let hash = SHA256.hash(data: try Data(contentsOf: archive)).map { String(format: "%02x", $0) }.joined()
        guard release.body.contains(hash) else { throw Failure("The download is damaged: its SHA-256 isn't the one of the release.") }
        try await run("/usr/bin/ditto", ["-x", "-k", archive.path, Self.folder.path])

        bubble.update("Installing…", 0.9)
        guard let installer = Bundle.main.path(forResource: "install", ofType: "sh") else { throw Failure("MagicPad is incomplete.") }
        UserDefaults.standard.set(version.description, forKey: Self.pendingKey)
        // When all is fine, the script quits this copy, puts the new one in its place and opens it. If anything goes wrong before
        // that, this copy just keeps running.
        try await run("/bin/bash", [installer, Self.folder.appendingPathComponent("MagicPad.app").path, target, version.description])
        throw Failure("The new version was installed, but this one is still running.")
    }

    private func download(_ url: URL, to place: URL) async throws {
        var follow: Timer?
        defer { follow?.invalidate() }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            let task = URLSession.shared.downloadTask(with: url) { file, response, error in
                done.resume(with: Result {
                    guard let file, let response else { throw error ?? Failure("The download failed.") }
                    try Self.check(response)
                    // The file is gone when this returns.
                    try FileManager.default.moveItem(at: file, to: place)
                })
            }
            let timer = Timer(timeInterval: 0.1, repeats: true) { [bubble] _ in
                MainActor.assumeIsolated { bubble.update("Downloading…", 0.8 * task.progress.fractionCompleted) }
            }
            RunLoop.main.add(timer, forMode: .common)
            follow = timer
            task.resume()
        }
    }

    nonisolated private static func check(_ response: URLResponse) throws {
        guard let status = (response as? HTTPURLResponse)?.statusCode, status != 200 else { return }
        throw Failure(
            status == 403 || status == 429
                ? "GitHub is limiting requests right now. Try again in an hour."
                : "GitHub answered with error \(status).")
    }

    /// Runs a program in the update folder and adds what it prints to the log.
    private func run(_ program: String, _ arguments: [String]) async throws {
        if !FileManager.default.fileExists(atPath: Self.log.path) {
            FileManager.default.createFile(atPath: Self.log.path, contents: nil)
        }
        let output = try FileHandle(forWritingTo: Self.log)
        defer { try? output.close() }
        try output.seekToEnd()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.currentDirectoryURL = Self.folder
        // Not the settings that MagicPad was started with: they decide which programs a script finds.
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory()]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        let status = try await withCheckedThrowingContinuation { (done: CheckedContinuation<Int32, Error>) in
            process.terminationHandler = { done.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch { done.resume(throwing: error) }
        }
        guard status == 0 else { throw Failure(Self.reason) }
    }

    /// The last line of the log says what went wrong.
    private static var reason: String {
        ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(whereSeparator: \.isNewline).last.map(String.init)
            ?? "The new version couldn't be installed."
    }

    #if DEV_BUILD
    /// Lets tests update from local files instead of GitHub.
    private static let testFolder = ProcessInfo.processInfo.environment["UPDATE_FROM"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) }
    #endif
}
