import XCTest
@testable import MagicPadCore

final class VersionTests: XCTestCase {
    func testComparesNumbersInsteadOfText() {
        XCTAssertTrue(Version("0.9.0")! < Version("0.10.0")!)
        XCTAssertTrue(Version("1.2.3")! < Version("2")!)
        XCTAssertFalse(Version("0.2.0")! < Version("0.2.0")!)
        XCTAssertFalse(Version("0.3")! < Version("0.2.9")!)
    }

    func testLeadingVAndMissingZerosMakeNoDifference() {
        XCTAssertEqual(Version("v1.2")!, Version("1.2.0")!)
        XCTAssertEqual(Version("v1.2.3")!.description, "1.2.3")
    }

    func testRejectsAnythingElse() {
        for text in ["", "v", "beta", "1..2", "1.2-beta", "1.2/../..", "-1", "1.2 "] {
            XCTAssertNil(Version(text), text)
        }
    }
}
