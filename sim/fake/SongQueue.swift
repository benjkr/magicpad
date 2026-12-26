import AppKit
import MagicPadCore

/// A made-up queue that answers at once.
final class SongQueue: @unchecked Sendable {
    static let shared = SongQueue()
    @MainActor var onFailure: ((Readout) -> Void)?
    /// Nil if Spotify isn't open.
    var list: SongList? = SongList(zip(titles.indices, titles).map { index, song in
        SongList.Song(uri: "spotify:track:\(index)", id: "\(index)", title: song.0, artist: song.1)
    })
    var isPlaying: Bool { Fake.isPlaying }
    var isAsking: Bool { false }
    var missing: Readout { Readout(symbol: "music.note.list", text: "Spotify Isn't Open") }

    @MainActor func start() { SongCovers.shared.want([]) }
    @MainActor func stop() {}
    func begin() {}
    func perform(_ action: ListAction, on seen: SongList) { list = seen.after(action) }

    private static let titles = [
        ("Night Drive", "The Paper Moons"), ("Golden Hour Letters", "Ada Fields"), ("Slow Tide", "Harbor & Vine"),
        ("Neon Garden", "Kite Club"), ("Paper Planes at Dawn", "Milo West"), ("Static Bloom", "Ferro"), ("Evergreen", "North Hollow"),
        ("Half Moon Hotel", "Ines Laurent"), ("Sunday Static", "The Paper Moons"), ("Lanterns", "Oda Quartet"), ("Glass Mountain", "Aurel"),
        ("Afterglow Avenue", "Kite Club"), ("The Long Way Home from the Harbor in the Rain", "Milo West, Ada Fields, North Hollow"),
        ("Tin Roof", "Ferro"), ("Blue Hour", "Ines Laurent"), ("Marigold", "Ada Fields"), ("Second Floor", "Harbor & Vine"),
        ("Low Sun", "Aurel"), ("Quiet Machines", "Kite Club"), ("Postcards", "Oda Quartet"), ("Silver Lake", "North Hollow"),
        ("Comet Season", "Milo West"), ("Old Maps", "The Paper Moons"), ("Velvet Static", "Ferro"), ("Open Window", "Ines Laurent"),
        ("Copper Wire", "Aurel"), ("Swim Out", "Harbor & Vine"), ("Last Train", "Kite Club"), ("Amber", "Ada Fields"), ("Goodnight, City", "Oda Quartet"),
    ]
}
