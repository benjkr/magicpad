// The little of Apple's XCTest that the unit tests use, which only comes with Xcode. check.py builds them with this.
import Foundation

var failures = 0

open class XCTestCase {
    public init() {}
    open func setUp() {}
    open func tearDown() {}
}

func run<Case: XCTestCase>(_ name: String, _ test: (Case) -> () -> Void, _ make: () -> Case) {
    let before = failures, one = make()
    one.setUp()
    test(one)()
    one.tearDown()
    if failures > before { print("FAIL units: \(name)") }
}

func XCTFail(_ message: String = "", line: UInt = #line) {
    failures += 1
    print("  line \(line): \(message)")
}

private func check(_ isRight: Bool, _ said: String, _ message: String, _ line: UInt) {
    if !isRight { XCTFail("\(said) \(message)", line: line) }
}

func XCTAssertEqual<T: Equatable>(_ a: @autoclosure () throws -> T, _ b: @autoclosure () throws -> T, _ message: String = "", line: UInt = #line) {
    let (a, b) = (try! a(), try! b())
    check(a == b, "\(a) != \(b)", message, line)
}
func XCTAssertEqual<T: FloatingPoint>(
    _ a: @autoclosure () throws -> T, _ b: @autoclosure () throws -> T, accuracy: T, _ message: String = "", line: UInt = #line
) {
    let (a, b) = (try! a(), try! b())
    check(abs(a - b) <= accuracy, "\(a) is not about \(b)", message, line)
}
func XCTAssertGreaterThan<T: Comparable>(_ a: @autoclosure () -> T, _ b: @autoclosure () -> T, _ message: String = "", line: UInt = #line) {
    let (a, b) = (a(), b())
    check(a > b, "\(a) <= \(b)", message, line)
}
func XCTAssertLessThan<T: Comparable>(_ a: @autoclosure () -> T, _ b: @autoclosure () -> T, _ message: String = "", line: UInt = #line) {
    let (a, b) = (a(), b())
    check(a < b, "\(a) >= \(b)", message, line)
}
func XCTAssertGreaterThanOrEqual<T: Comparable>(_ a: @autoclosure () -> T, _ b: @autoclosure () -> T, _ message: String = "", line: UInt = #line) {
    let (a, b) = (a(), b())
    check(a >= b, "\(a) < \(b)", message, line)
}
func XCTAssertLessThanOrEqual<T: Comparable>(_ a: @autoclosure () -> T, _ b: @autoclosure () -> T, _ message: String = "", line: UInt = #line) {
    let (a, b) = (a(), b())
    check(a <= b, "\(a) > \(b)", message, line)
}
func XCTAssertTrue(_ value: @autoclosure () -> Bool, _ message: String = "", line: UInt = #line) { check(value(), "false", message, line) }
func XCTAssertFalse(_ value: @autoclosure () -> Bool, _ message: String = "", line: UInt = #line) { check(!value(), "true", message, line) }
func XCTAssertNil(_ value: @autoclosure () -> Any?, _ message: String = "", line: UInt = #line) {
    let value = value()
    check(value == nil, "\(value.map { "\($0)" } ?? "")", message, line)
}
func XCTAssertNotNil(_ value: @autoclosure () -> Any?, _ message: String = "", line: UInt = #line) { check(value() != nil, "nil", message, line) }
