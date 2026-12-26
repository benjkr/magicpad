import Foundation

/// The song that is playing and those that come next, as Spotify tells them.
public struct SongList: Equatable, Sendable {
    public struct Song: Equatable, Sendable {
        public var uri: String
        /// Tells apart the same song if it is there twice.
        public var id: String
        public var title: String
        public var artist: String

        public init(uri: String, id: String, title: String, artist: String) {
            self.uri = uri
            self.id = id
            self.title = title
            self.artist = artist
        }
    }

    /// The first one is playing.
    public var songs: [Song]

    public init(_ songs: [Song]) { self.songs = songs }

    // MARK: Reading

    private struct Answer: Decodable {
        struct Track: Decodable {
            var uri: String
            var uid: String?
            var name: String?
            var artist: String?
        }
        var currently_playing: Track?
        var next_tracks: [Track]?
    }

    /// From what `spotify_cli queue --format json` says. Nil if nothing is playing, or if it says something else.
    public init?(json: Data) {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: json), let playing = answer.currently_playing else { return nil }
        var seen: [String: Int] = [:]
        songs = ([playing] + (answer.next_tracks ?? [])).map { track in
            let id = track.uid.flatMap { $0.isEmpty ? nil : $0 } ?? track.uri
            seen[id, default: 0] += 1
            return Song(
                uri: track.uri, id: seen[id] == 1 ? id : "\(id) \(seen[id] ?? 0)", title: Self.short(track.name ?? ""),
                artist: track.artist ?? "")
        }
    }

    /// Without what only says which release it is, like "- Remastered 2011". The names in the list have little room.
    static func short(_ title: String) -> String {
        guard let dash = title.range(of: " - ", options: .backwards), dash.lowerBound > title.startIndex,
              title[dash.upperBound...].range(of: "remaster", options: .caseInsensitive) != nil
        else { return title }
        return String(title[..<dash.lowerBound])
    }

    // MARK: Changing

    /// How it is after that. A song that is chosen plays, and those before it stay in the list.
    public func after(_ action: ListAction) -> SongList {
        var songs = songs
        switch action {
        case .choose(let index):
            guard index > 0, songs.indices.contains(index) else { return self }
            songs[0] = songs.remove(at: index)
        case .move(let from, let to):
            guard from > 0, to > 0, songs.indices.contains(from), songs.indices.contains(to) else { return self }
            songs.insert(songs.remove(at: from), at: to)
        case .remove(let index):
            guard index > 0, songs.indices.contains(index) else { return self }
            songs.remove(at: index)
        }
        return SongList(songs)
    }

    /// What to tell `spotify_cli` so that this happens to the same song, wherever it is by `now`. Nil if it is no longer there.
    /// Spotify counts from the first one that comes next.
    public func commands(for action: ListAction, now: SongList) -> [[String]]? {
        let next = Array(now.songs.dropFirst())
        // A song that was just moved can have another id.
        func find(_ song: Song, in list: [Song]) -> Int? {
            list.firstIndex { $0.id == song.id } ?? list.firstIndex { $0.uri == song.uri }
        }
        func place(of index: Int) -> Int? { songs.indices.contains(index) ? find(songs[index], in: next) : nil }
        func move(_ from: Int, _ to: Int) -> [[String]] { from == to ? [] : [["queue", "move", String(from), String(to)]] }
        switch action {
        case .choose(let index): return place(of: index).map { move($0, 0) + [["next"]] }
        case .remove(let index): return place(of: index).map { [["queue", "remove", String($0)]] }
        case .move(let from, let to):
            guard let old = place(of: from) else { return nil }
            // Behind the same song as in the list that the finger saw.
            let changed = after(action)
            var rest = next
            rest.remove(at: old)
            guard to > 1, changed.songs.indices.contains(to) else { return move(old, 0) }
            let before = changed.songs[to - 1]
            if now.songs.first?.id == before.id { return move(old, 0) }
            let new = find(before, in: rest).map { $0 + 1 } ?? min(to - 1, rest.count)
            return move(old, new)
        }
    }
}
