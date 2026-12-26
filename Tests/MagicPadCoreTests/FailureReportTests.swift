import XCTest
@testable import MagicPadCore

final class FailureReportTests: XCTestCase {
    private func report(new: String? = "0.2.5", log: String? = nil) -> String {
        FailureReport(
            installed: "0.2.4", new: new, step: "Installing", error: "It isn't signed.",
            date: Date(timeIntervalSince1970: 0),
            system: [("macOS", "27.0"), ("Swift", "Swift 6.4\nTarget: arm64\n"), ("SDK", "")],
            log: log, home: "/Users/someone"
        ).text
    }

    func testSaysWhatWasInstalledWhereAndWhy() {
        let text = report(log: "error: oops")
        for part in [
            "Installed version: 0.2.4\n", "Version it tried to install: 0.2.5\n", "this repo at tag `v0.2.5`.", "during: Installing\n",
            "shown: It isn't signed.\n", "1970-01-01T00:00:00Z", "- macOS: 27.0\n", "- Swift: Swift 6.4; Target: arm64\n",
            "- SDK: unknown\n", "~~~~\nerror: oops\n~~~~",
        ] {
            XCTAssertTrue(text.contains(part))
        }
    }

    func testLeavesOutTheUsersName() {
        let text = report(log: "/Users/someone/Applications/MagicPad.app is missing")
        XCTAssertTrue(text.contains("~/Applications/MagicPad.app is missing"))
        XCTAssertFalse(text.contains("someone"))
    }

    func testWorksWithoutANewVersionOrLog() {
        let text = report(new: nil, log: "\n")
        XCTAssertTrue(text.contains("tried to install: none found yet\n- Failed"))
        XCTAssertFalse(text.contains("at tag"))
        XCTAssertTrue(text.contains("it failed before anything was installed"))
    }

    func testKeepsTheStartAndEndOfAVeryLongLog() {
        let middle = String(repeating: "x", count: FailureReport.longestLog)
        let text = report(log: "first" + middle + "last")
        XCTAssertTrue(text.contains("~~~~\nfirstx"))
        XCTAssertTrue(text.contains("xlast\n~~~~"))
        XCTAssertTrue(text.contains("[9 characters left out]"))
    }
}
