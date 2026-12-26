import XCTest
@testable import MagicPadCore

final class SongListTests: XCTestCase {
    private func list(_ ids: String) -> SongList {
        SongList(ids.map { SongList.Song(uri: "spotify:track:\($0)", id: String($0), title: String($0), artist: "") })
    }
    private func ids(_ list: SongList) -> String { list.songs.map(\.id).joined() }

    func testReadsWhatSpotifySays() {
        let json = """
            {"currently_playing":{"uri":"spotify:track:1","uid":"a","name":"One","artist":"Ann","provider":"context"},
            "next_tracks":[{"uri":"spotify:track:2","uid":"b","name":"Two - 2018 Remaster","artist":"Bob","provider":"queue"},
            {"uri":"spotify:track:2","uid":"b","name":"Two - Live","artist":"Bob"},{"uri":"spotify:track:3"}],"revision":18420274515899666657}
            """
        let songs = SongList(json: Data(json.utf8))?.songs
        XCTAssertEqual(songs?.map(\.title), ["One", "Two", "Two - Live", ""])
        XCTAssertEqual(songs?.map(\.artist), ["Ann", "Bob", "Bob", ""])
        XCTAssertEqual(songs?.map(\.uri), ["spotify:track:1", "spotify:track:2", "spotify:track:2", "spotify:track:3"])
        XCTAssertEqual(Set(songs?.map(\.id) ?? []).count, 4)
        XCTAssertNil(SongList(json: Data("Spotify desktop client is not running".utf8)))
        XCTAssertNil(SongList(json: Data("{\"currently_playing\":null,\"next_tracks\":[]}".utf8)))
    }

    func testShortTitles() {
        XCTAssertEqual(SongList.short("Who Wants To Live Forever - Remastered 2011"), "Who Wants To Live Forever")
        XCTAssertEqual(SongList.short("Heart Of Glass - Remix"), "Heart Of Glass - Remix")
        XCTAssertEqual(SongList.short("A - B - 2015 Remaster"), "A - B")
        XCTAssertEqual(SongList.short("Remaster"), "Remaster")
    }

    func testHowItIsAfterwards() {
        XCTAssertEqual(ids(list("abcde").after(.choose(3))), "dbce")
        XCTAssertEqual(ids(list("abcde").after(.move(from: 4, to: 1))), "aebcd")
        XCTAssertEqual(ids(list("abcde").after(.move(from: 1, to: 3))), "acdbe")
        XCTAssertEqual(ids(list("abcde").after(.remove(2))), "abde")
        for action in [ListAction.choose(9), .choose(0), .remove(0), .move(from: 0, to: 2), .move(from: 2, to: 9)] {
            XCTAssertEqual(ids(list("abcde").after(action)), "abcde")
        }
    }

    /// What Spotify does with these commands.
    private func run(_ commands: [[String]]?, on list: SongList) -> String? {
        guard let commands else { return nil }
        var songs = list.songs
        for command in commands {
            let numbers = command.compactMap(Int.init)
            switch command.prefix(2) {
            case ["next"]: songs.removeFirst()
            case ["queue", "move"]: songs.insert(songs.remove(at: numbers[0] + 1), at: numbers[1] + 1)
            case ["queue", "remove"]: songs.remove(at: numbers[0] + 1)
            default: XCTFail("\(command)")
            }
        }
        return songs.map(\.id).joined()
    }

    func testCommandsDoTheSame() {
        let list = list("abcdef")
        var actions: [ListAction] = (1...5).flatMap { [.choose($0), .remove($0)] }
        for from in 1...5 { for to in 1...5 { actions.append(.move(from: from, to: to)) } }
        for action in actions {
            XCTAssertEqual(run(list.commands(for: action, now: list), on: list), ids(list.after(action)), "\(action)")
        }
        XCTAssertEqual(list.commands(for: .choose(1), now: list), [["next"]])
        XCTAssertEqual(list.commands(for: .choose(3), now: list), [["queue", "move", "2", "0"], ["next"]])
    }

    func testFindsTheSameSongInAListThatHasChanged() {
        // The next song started, and another one was added.
        let seen = list("abcdef"), now = list("bxcdef")
        XCTAssertEqual(run(seen.commands(for: .choose(3), now: now), on: now), "dxcef")
        XCTAssertEqual(run(seen.commands(for: .remove(4), now: now), on: now), "bxcdf")
        XCTAssertEqual(run(seen.commands(for: .move(from: 5, to: 3), now: now), on: now), "bxcfde")
        XCTAssertNil(seen.commands(for: .choose(1), now: now))
        // The one that it should come after is playing by now, or gone.
        XCTAssertEqual(run(seen.commands(for: .move(from: 5, to: 2), now: list("bcdef")), on: list("bcdef")), "bfcde")
        XCTAssertEqual(run(seen.commands(for: .move(from: 5, to: 3), now: list("xbdef")), on: list("xbdef")), "xbdfe")
    }

    func testFindsASongThatGotAnotherIdWhenItWasMoved() {
        func song(_ name: String, id: String? = nil) -> SongList.Song { .init(uri: name, id: id ?? name, title: name, artist: "") }
        let seen = SongList(["a", "b", "c", "d"].map { song($0) })
        let now = SongList([song("a"), song("b"), song("c", id: "new"), song("d")])
        XCTAssertEqual(seen.commands(for: .remove(2), now: now), [["queue", "remove", "1"]])
        XCTAssertEqual(seen.commands(for: .move(from: 3, to: 1), now: now), [["queue", "move", "2", "0"]])
        XCTAssertEqual(seen.commands(for: .move(from: 1, to: 2), now: now), [["queue", "move", "0", "1"]])
    }
}
