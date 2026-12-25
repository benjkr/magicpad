import AppKit
import MagicPadCore

/// Updates MagicPad from its releases on GitHub. Those contain the source and not a finished app,
/// so this builds it on this Mac, with the same script as the first time.
@MainActor
final class Updater {
    private struct Release: Decodable {
        let tag_name: String
        let html_url: URL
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
            attempt { try await self.install(release.tag_name, latest) }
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

    private func install(_ tag: String, _ version: Version) async throws {
        let files = FileManager.default
        try? files.removeItem(at: Self.folder)
        try files.createDirectory(at: Self.folder, withIntermediateDirectories: true)

        bubble.show(.working("Downloading…", 0))
        var url = URL(string: "https://github.com/\(Self.repository)/archive/refs/tags/\(tag).tar.gz")!
        #if DEV_BUILD
        if let test = Self.testFolder { url = test.appendingPathComponent("source.tar.gz") }
        #endif
        let (download, response) = try await URLSession.shared.download(from: url)
        try Self.check(response)
        let archive = Self.folder.appendingPathComponent("source.tar.gz")
        try files.moveItem(at: download, to: archive)
        try await run("/usr/bin/tar", ["-xzf", archive.path, "--strip-components", "1"])

        bubble.update("Building…", 0.05)  // Without bringing it back if it was closed.
        var progress = BuildProgress(time: ProcessInfo.processInfo.systemUptime)
        let follow = Timer(timeInterval: 0.2, repeats: true) { [bubble] _ in
            MainActor.assumeIsolated {
                let log = (try? String(contentsOf: Self.log, encoding: .utf8)) ?? ""
                progress.update(log: log, time: ProcessInfo.processInfo.systemUptime)
                bubble.update(progress.isBuilt ? "Installing…" : "Building…", 0.05 + 0.95 * progress.fraction)
            }
        }
        RunLoop.main.add(follow, forMode: .common)
        defer { follow.invalidate() }
        UserDefaults.standard.set(version.description, forKey: Self.pendingKey)
        // When the build has worked, the script quits this copy, puts the new one in its place and
        // opens it. If anything goes wrong before that, this copy just keeps running.
        try await run("/bin/bash", ["build-run.sh", "--install", Bundle.main.bundlePath])
        throw Failure("The new version was built, but this one is still running.")
    }

    private static func check(_ response: URLResponse) throws {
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
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        let status = try await withCheckedThrowingContinuation { (done: CheckedContinuation<Int32, Error>) in
            process.terminationHandler = { done.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch { done.resume(throwing: error) }
        }
        guard status == 0 else { throw Failure(Self.reason) }
    }

    /// The line of the log that says what went wrong.
    private static var reason: String {
        let lines = ((try? String(contentsOf: log, encoding: .utf8)) ?? "")
            .split(whereSeparator: \.isNewline).map(String.init)
        if let line = lines.first(where: { $0.contains("error: ") }), let start = line.range(of: "error: ") {
            return "The new version doesn't build on this Mac: \(line[start.upperBound...])."
        }
        return lines.last ?? "The build didn't start."
    }

    #if DEV_BUILD
    /// Lets tests update from local files instead of GitHub.
    private static let testFolder = ProcessInfo.processInfo.environment["UPDATE_FROM"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) }
    #endif
}
