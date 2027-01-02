import XCTest
@testable import MagicPadCore

final class ListedWindowTests: XCTestCase {
    private func isElsewhere(_ title: String, _ width: Double, _ height: Double, in spaces: [UInt64], shown: Set<UInt64> = [1]) -> Bool {
        ListedWindow(id: 1, title: title, width: width, height: height).isElsewhere(in: spaces, shown: shown)
    }

    func testFindsThoseInOtherSpaces() {
        XCTAssertTrue(isElsewhere("News", 1512, 982, in: [4]))
        XCTAssertTrue(isElsewhere("News", 1512, 982, in: [4], shown: [1, 7]))
        XCTAssertFalse(isElsewhere("News", 1512, 982, in: [1]))
        // On the other screen.
        XCTAssertFalse(isElsewhere("News", 1512, 982, in: [7], shown: [1, 7]))
        // In all spaces.
        XCTAssertFalse(isElsewhere("News", 1512, 982, in: [1, 4, 7]))
    }

    func testLeavesOutWhatNobodySees() {
        XCTAssertFalse(isElsewhere("", 500, 500, in: []))
        XCTAssertFalse(isElsewhere("", 1920, 32, in: [4]))
        XCTAssertFalse(isElsewhere("Helper", 1, 1, in: [4]))
    }

    func testFindsThemWithoutTheirTitles() { XCTAssertTrue(isElsewhere("", 1512, 982, in: [4])) }
}
