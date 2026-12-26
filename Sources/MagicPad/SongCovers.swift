import AppKit
import ImageIO

/// The covers of songs in the queue of Spotify.
///
/// Spotify's own program doesn't tell them. But Spotify has a public address that says for any link to a song where its cover is, for
/// previews of links. Only the songs that can be seen and a few more are looked up, each of them once: the covers stay in the
/// folder for caches.
final class SongCovers: @unchecked Sendable {
    static let shared = SongCovers()

    struct Cover {
        let image: CGImage
        /// The colors of the cover, without any shapes. Clear at the top.
        let glow: CGImage?
    }

    /// Called on the main thread when there is a new one.
    @MainActor var onCover: ((String) -> Void)?

    /// How many are looked up at the same time, how often if it fails, and how many stay in the folder.
    private static let most = 4, tries = 3, kept = 1500
    private static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "MagicPad", isDirectory: true)
        .appendingPathComponent("covers", isDirectory: true)

    private struct Found: Decodable { let thumbnail_url: String? }

    private let lock = NSLock()
    private var covers: [String: Cover] = [:]
    /// The most important one first.
    private var wanted: [String] = []
    private var busy: Set<String> = []
    private var failures: [String: Int] = [:]
    private var isTidy = false

    private let queue = DispatchQueue(label: "MagicPad.covers", qos: .userInitiated)
    private let session: URLSession = {
        // Without cookies, so that nothing says who is asking.
        let settings = URLSessionConfiguration.ephemeral
        settings.httpShouldSetCookies = false
        settings.timeoutIntervalForRequest = 10
        return URLSession(configuration: settings)
    }()

    func cover(of song: String) -> Cover? { lock.withLock { covers[song] } }

    /// Gets these, the first one first. Those that were asked for before and haven't started yet are forgotten.
    func want(_ songs: [String]) {
        guard !songs.isEmpty else { return }
        lock.withLock { wanted = songs.filter { covers[$0] == nil } }
        queue.async { [self] in
            getMore()
            tidy()
        }
    }

    /// Only on the queue, like everything below.
    private func getMore() {
        while let song = nextSong() {
            // Songs from the user's own files have no cover there.
            let parts = song.split(separator: ":").map(String.init)
            guard parts.count == 3, parts[0] == "spotify", parts[2].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
                finish(song, nil, canTryAgain: false)
                continue
            }
            let file = Self.folder.appendingPathComponent(parts[2] + ".jpg")
            if let data = try? Data(contentsOf: file), let cover = Self.cover(from: data) {
                finish(song, cover)
                continue
            }
            Task { [self] in
                let data = await download(song)
                queue.async { [self] in
                    let cover = data.flatMap(Self.cover)
                    if cover != nil, let data {
                        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                        try? data.write(to: file, options: .atomic)
                    }
                    finish(song, cover)
                    getMore()
                }
            }
        }
    }

    private func nextSong() -> String? {
        lock.withLock {
            guard busy.count < Self.most else { return nil }
            guard let place = wanted.firstIndex(where: {
                covers[$0] == nil && !busy.contains($0) && failures[$0, default: 0] < Self.tries
            }) else { return nil }
            busy.insert(wanted[place])
            return wanted.remove(at: place)
        }
    }

    private func finish(_ song: String, _ cover: Cover?, canTryAgain: Bool = true) {
        let triesAgain = lock.withLock { () -> Bool in
            busy.remove(song)
            covers[song] = cover
            // They take little room, but the app can run for weeks.
            if covers.count > 400, let other = covers.keys.first(where: { $0 != song && !wanted.contains($0) }) { covers[other] = nil }
            guard cover == nil else {
                failures[song] = nil
                return false
            }
            failures[song] = canTryAgain ? failures[song, default: 0] + 1 : Self.tries
            return failures[song, default: 0] < Self.tries
        }
        if cover != nil { DispatchQueue.main.async { MainActor.assumeIsolated { self.onCover?(song) } } }
        guard cover == nil, canTryAgain else { return }
        queue.asyncAfter(deadline: .now() + (triesAgain ? 1 : 60)) { [self] in
            lock.withLock {
                if !triesAgain { failures[song] = nil }
                if triesAgain, !wanted.contains(song) { wanted.append(song) }
            }
            getMore()
        }
    }

    private func download(_ song: String) async -> Data? {
        guard let question = URL(string: "https://open.spotify.com/oembed?url=\(song)"),
              let (answer, _) = try? await session.data(from: question),
              let text = (try? JSONDecoder().decode(Found.self, from: answer))?.thumbnail_url,
              let place = URL(string: text), place.scheme == "https", let host = place.host,
              [".spotifycdn.com", ".scdn.co"].contains(where: host.hasSuffix),
              let (data, response) = try? await session.data(from: place), (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return data
    }

    /// Once is enough: the oldest ones go when there are very many.
    private func tidy() {
        guard !isTidy else { return }
        isTidy = true
        let key = URLResourceKey.contentModificationDateKey
        guard let files = try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: [key]),
              files.count > Self.kept else { return }
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: [key]))?.contentModificationDate ?? .distantPast) }
        for (file, _) in dated.sorted(by: { $0.1 < $1.1 }).prefix(files.count - Self.kept) { try? FileManager.default.removeItem(at: file) }
    }

    /// No larger than it is ever shown, so that drawing it takes no time.
    private static func cover(from data: Data) -> Cover? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 160,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return Cover(image: image, glow: NowPlaying.glow(of: image))
    }
}
