import XCTest
@testable import MagicPadCore

final class WindowsOfferTests: XCTestCase {
    private let states = [PermissionState.missing, .afterRestart, .allowed]

    func testOffersWindowsOnce() {
        var offer = WindowsOffer(choice: nil, wasSeen: false)
        for state in states { XCTAssertTrue(offer.comesUp(accessibility: state, screenRecording: .missing)) }
        offer.wasSeen = true
        XCTAssertFalse(offer.mayComeUp)
        XCTAssertFalse(offer.comesUp(accessibility: .missing, screenRecording: .missing))
    }

    func testAsksWhileTurnedOnButNotAllowed() {
        for wasSeen in [false, true] {
            let offer = WindowsOffer(choice: true, wasSeen: wasSeen)
            for state in states { XCTAssertTrue(offer.comesUp(accessibility: .missing, screenRecording: state)) }
        }
    }

    func testNotNowEndsIt() {
        for choice in [nil, true] as [Bool?] {
            var offer = WindowsOffer(choice: choice, wasSeen: true)
            offer.decline()
            XCTAssertEqual(offer.choice, false)
            XCTAssertFalse(offer.mayComeUp)
            for state in states { XCTAssertFalse(offer.comesUp(accessibility: state, screenRecording: state)) }
        }
    }

    func testStaysAwayFromThoseWhoTurnedItOff() {
        XCTAssertFalse(WindowsOffer(choice: false, wasSeen: false).comesUp(accessibility: .missing, screenRecording: .missing))
    }

    func testMissingPicturesAreMentionedOnce() {
        for state in [PermissionState.missing, .afterRestart] {
            XCTAssertTrue(WindowsOffer(choice: true, wasSeen: false).comesUp(accessibility: .allowed, screenRecording: state))
            XCTAssertFalse(WindowsOffer(choice: true, wasSeen: true).comesUp(accessibility: .allowed, screenRecording: state))
        }
    }

    func testNothingToAskWhenAllIsAllowed() {
        for wasSeen in [false, true] {
            XCTAssertFalse(WindowsOffer(choice: true, wasSeen: wasSeen).comesUp(accessibility: .allowed, screenRecording: .allowed))
        }
    }

    func testSomeAppsAreEnoughToStayAwayButTheBadgeSaysSo() {
        let offer = WindowsOffer(choice: true, wasSeen: true)
        for state in states { XCTAssertFalse(offer.comesUp(accessibility: .someApps, screenRecording: state)) }
        XCTAssertEqual(offer.badge(accessibility: .someApps, screenRecording: .allowed), .windows)
        XCTAssertEqual([PermissionState.missing, .afterRestart, .someApps, .allowed].map(\.isUsable), [false, false, true, true])
    }

    func testComesBackAfterARestart() {
        let now = Date(timeIntervalSince1970: 1000)
        XCTAssertTrue(WindowsOffer.comesBack(openAt: now.addingTimeInterval(-5), now: now))
        XCTAssertFalse(WindowsOffer.comesBack(openAt: now.addingTimeInterval(-600), now: now))
        XCTAssertFalse(WindowsOffer.comesBack(openAt: now.addingTimeInterval(600), now: now))
        XCTAssertFalse(WindowsOffer.comesBack(openAt: nil, now: now))
    }

    func testTheBadgeSaysWhatIsMissing() {
        func badge(_ choice: Bool?, _ accessibility: PermissionState, _ screenRecording: PermissionState) -> WindowsBadge? {
            WindowsOffer(choice: choice, wasSeen: true).badge(accessibility: accessibility, screenRecording: screenRecording)
        }
        XCTAssertEqual(badge(nil, .missing, .missing), .windows)
        XCTAssertEqual(badge(true, .missing, .allowed), .windows)
        // After Not Now, it stays quiet.
        XCTAssertEqual(badge(false, .missing, .missing), .off)
        XCTAssertEqual(badge(true, .allowed, .missing), .pictures)
        XCTAssertEqual(badge(true, .allowed, .afterRestart), .pictures)
        XCTAssertNil(badge(true, .allowed, .allowed))
        // Allowed, but turned off in the menu.
        XCTAssertNil(badge(false, .allowed, .missing))
        XCTAssertEqual([WindowsBadge.windows, .off, .pictures].map(\.isUrgent), [true, false, false])
    }
}
