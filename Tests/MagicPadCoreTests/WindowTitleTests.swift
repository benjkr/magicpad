import XCTest
@testable import MagicPadCore

final class WindowTitleTests: XCTestCase {
    func testLeavesOutTheNameOfTheApp() {
        XCTAssertEqual(WindowTitle.short("News - Google Chrome", app: "Google Chrome"), "News")
        XCTAssertEqual(WindowTitle.short("News – Safari", app: "Safari"), "News")
        XCTAssertEqual(WindowTitle.short("Inbox - Google Chrome - Work", app: "Google Chrome"), "Inbox - Work")
    }

    func testLeavesOtherTitlesAlone() {
        XCTAssertEqual(WindowTitle.short("Letter.txt", app: "TextEdit"), "Letter.txt")
        XCTAssertEqual(WindowTitle.short("Safari", app: "Safari"), "Safari")
        XCTAssertEqual(WindowTitle.short("Why - Notesbook", app: "Notes"), "Why - Notesbook")
        XCTAssertEqual(WindowTitle.short("", app: "Notes"), "Notes")
    }
}
