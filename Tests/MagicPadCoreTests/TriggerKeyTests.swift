import XCTest
@testable import MagicPadCore

final class TriggerKeyTests: XCTestCase {
    func testBothOptionKeysUntilTheUserChooses() {
        XCTAssertEqual(TriggerKey.load(nil), [.leftOption, .rightOption])
        XCTAssertEqual(TriggerKey.load([]), TriggerKey.standard)
        XCTAssertEqual(TriggerKey.load(["shift", "a"]), TriggerKey.standard)
    }

    func testIsTheSameAfterSaving() {
        let keys: Set<TriggerKey> = [.leftOption, .rightCommand]
        XCTAssertEqual(TriggerKey.save(keys), ["leftOption", "rightCommand"])
        XCTAssertEqual(TriggerKey.load(TriggerKey.save(keys) + ["somethingNew"]), keys)
    }

    func testTheLastKeyStays() {
        let one = TriggerKey.turn(.rightOption, in: TriggerKey.standard)
        XCTAssertEqual(one, [.leftOption])
        XCTAssertNil(TriggerKey.turn(.leftOption, in: one!))
        XCTAssertEqual(TriggerKey.turn(.rightCommand, in: one!), [.leftOption, .rightCommand])
    }

    func testNamesWhatToHold() {
        XCTAssertEqual(TriggerKey.name(of: [.leftOption, .rightOption]), "Option")
        XCTAssertEqual(TriggerKey.name(of: [.rightCommand]), "Right Command")
        XCTAssertEqual(TriggerKey.name(of: [.rightCommand, .leftOption]), "Option or Command")
        XCTAssertEqual(TriggerKey.name(of: [.function, .control, .leftOption]), "a Key")
    }
}
