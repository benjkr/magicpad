import XCTest
@testable import MagicPadCore

final class CallTreeTests: XCTestCase {
    private let text = """
        Analysis of sampling MagicPad (pid 1) every 20 milliseconds
        ----

        Call graph:
            100 Thread_1   DispatchQueue_1: com.apple.main-thread  (serial)
            + 100 start  (in dyld) + 3240  [0x7ff803a721d8]
            +   100 main  (in MagicPad) + 63  [0x10aa5a57f]
            +     90 __CFRunLoopServiceMachPort  (in CoreFoundation) + 145  [0x7ff803f1363f]
            +     ! 90 mach_msg2_trap  (in libsystem_kernel.dylib) + 10  [0x7ff803e13b4e]
            +     10 -[NSView layout]  (in AppKit) + 5,7  [0x1,0x2]
            +       7 draw(_:)  (in MagicPad) + 5  [0x1]
            +       3 mach_msg2_trap  (in libsystem_kernel.dylib) + 10  [0x7ff803e13b4e]
            100 Thread_2: recorder
              100 start_wqthread  (in libsystem_pthread.dylib) + 15  [0x1]
                100 __workq_kernreturn  (in libsystem_kernel.dylib) + 10  [0x1]
            100 Thread_3
              100 mach_msg2_trap  (in libsystem_kernel.dylib) + 10  [0x1]

        Total number in stack (recursive counted multiple, when >=5):

        Sort by top of stack, same collapsed (when >= 5):
                mach_msg2_trap  (in libsystem_kernel.dylib)        93
        """

    func testLeavesOutWaitingForSomethingToDo() {
        let tree = CallTree(text)
        XCTAssertEqual(tree.looks, 100)
        XCTAssertEqual(tree.threads.count, 1)
        XCTAssertEqual(tree.threads[0].name, "Thread_1 DispatchQueue_1: com.apple.main-thread (serial)")
        XCTAssertEqual(tree.threads[0].count, 10)
    }

    func testKeepsWaitingForAnAnswer() {
        XCTAssertEqual(CallTree(text).hottest(5).map { "\($0.count) \($0.name)" }, ["7 draw(_:)", "3 mach_msg2_trap"])
    }

    func testShowsOwnFunctionsAndWhereItBranches() {
        XCTAssertEqual(CallTree(text).lines(10, own: "MagicPad"), [
            "10 Thread_1 DispatchQueue_1: com.apple.main-thread (serial)", "  10 main (MagicPad)", "    10 -[NSView layout] (AppKit)",
            "      7 draw(_:) (MagicPad)", "      3 mach_msg2_trap (libsystem_kernel.dylib)",
        ])
    }

    func testLeavesOutTheRarestIfItIsTooLong() {
        XCTAssertEqual(CallTree(text).lines(4, own: "MagicPad").last, "      7 draw(_:) (MagicPad)")
        XCTAssertEqual(CallTree(text).lines(0, own: "MagicPad"), [])
    }

    func testSkipsFunctionsWithoutAName() {
        let tree = CallTree("Call graph:\n    9 Thread_1\n      9 ???  (in SwiftUI)  load address 0x1 + 0x2  [0x3]\n        5 a  (in A) + 1  [0x1]\n        4 b  (in A) + 1  [0x1]")
        XCTAssertEqual(tree.lines(10, own: "MagicPad"), ["9 Thread_1", "  5 a (A)", "  4 b (A)"])
    }

    func testIsEmptyForAnythingElse() {
        XCTAssertEqual(CallTree("sample cannot examine process 1").looks, 0)
        XCTAssertEqual(CallTree("").lines(10, own: "MagicPad"), [])
    }
}
