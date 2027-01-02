import XCTest
@testable import MagicPadCore

final class PerformanceReportTests: XCTestCase {
    private func step(_ start: Double, _ scene: String, _ length: Double = 1, gpu: Double? = nil, longest: Double = 0) -> PerformanceReport.Step {
        var use = ResourceUse()
        use.length = length
        use.mainThread = length / 10
        use.windowServerGPU = gpu
        use.longestTurn = longest
        return .init(start: start, scene: scene, use: use)
    }

    private func report(_ steps: [PerformanceReport.Step], sample: String? = nil) -> PerformanceReport {
        var mover = PerformanceReport.Mover()
        mover.add(0.001)
        mover.add(0.003)
        return PerformanceReport(
            date: Date(timeIntervalSince1970: 0), system: [("macOS", "27.3"), ("Mac", "")], app: [("It is in", "/Users/someone/MagicPad.app")], steps: steps,
            layers: ["Popup": ["- 1 window"]], movers: ["Popup": ["AppRowContent": mover]], sample: sample, sampleInterval: 20, home: "/Users/someone")
    }

    func testPutsTheSameSceneTogether() {
        let scenes = report([
            step(0, "Nothing", 2, gpu: 0.1), step(2, "Popup", 1, gpu: 0.5, longest: 0.02), step(3, "Popup", 1, gpu: 0.3), step(4, "Nothing", 1, gpu: 0.1),
        ]).scenes
        XCTAssertEqual(scenes.map(\.scene), ["Nothing", "Popup"])
        XCTAssertEqual(scenes.map(\.times), [2, 1])
        XCTAssertEqual(scenes[1].use.length, 2)
        XCTAssertEqual(scenes[1].use.windowServerGPU ?? 0, 0.8, accuracy: 1e-9)
        XCTAssertEqual(scenes[1].use.gpuShare ?? 0, 0.4, accuracy: 1e-9)
        XCTAssertEqual(scenes[1].use.longestTurn, 0.02)
    }

    func testSaysWhatEachSceneTook() {
        let text = report([step(0, "Nothing", 2, gpu: 0.1), step(2, "Popup", 1, gpu: 0.5)]).text
        XCTAssertTrue(text.contains("| Nothing | 2.0 s | 1 | 5.0% | – | – | – | – | 10.0% |"))
        XCTAssertTrue(text.contains("| Popup | 1.0 s | 1 | 50.0% |"))
        XCTAssertTrue(text.contains("| 2.0 s | 1.00 s | Popup | 50.0% |"))
        XCTAssertTrue(text.contains("### Popup\n\n- 1 window"))
        XCTAssertTrue(text.contains("| Popup | AppRowContent | 2 | 0.4% | 2.00 ms | 3.00 ms |"))
        XCTAssertTrue(text.contains("- Mac: unknown"))
        XCTAssertTrue(text.contains("`sample` didn't run"))
    }

    func testSaysWhatToLookAtFirst() {
        var idle = step(0, "Nothing", 10, gpu: 0.5)
        idle.use.frames = 7
        idle.use.mainThread = 0
        var popup = step(10, "Popup", 2, gpu: 0.9, longest: 0.05)
        (popup.use.frames, popup.use.late, popup.use.verySlowTurns) = (100, 10, 2)
        var report = report([idle, popup, step(12, "Queue", 10, gpu: 2)])
        report.layers["Queue"] = ["  - Animations: 1x opacity without an end"]
        XCTAssertEqual(report.findings, [
            "Queue: the graphics processor was busy 20.0% of 10.0 s, 15.0 points more than with nothing on the screen.",
            "Popup: the graphics processor was busy 45.0% of 2.0 s, 40.0 points more than with nothing on the screen.",
            "MagicPad calculated 7 frames while nothing of it was on the screen. It should be none.", "Popup: 10 of 100 frames came too late.",
            "Popup: the main thread was busy for more than 33 ms in one go, 2 times, 50.0 ms at most.", "Queue: there are animations that never end.",
        ])
        XCTAssertEqual(self.report([]).findings.count, 1)
        XCTAssertTrue(self.report([step(0, "Popup", gpu: 0.5)]).findings.contains { $0.hasPrefix("There is nothing to compare with") })
    }

    func testCanBeReadWithoutKnowingMagicPad() {
        let text = report([]).text
        for part in ["https://github.com/benjkr/magicpad", "## Your task", "`AGENTS.md`", "## What stands out"] { XCTAssertTrue(text.contains(part)) }
    }

    func testAddsWhatMacOSDidNotSayAsUnknown() {
        var sum = ResourceUse()
        sum += step(0, "Popup").use
        XCTAssertNil(sum.windowServerGPU)
        XCTAssertNil(sum.gpuShare)
        sum += step(0, "Popup", gpu: 0.2).use
        XCTAssertEqual(sum.windowServerGPU, 0.2)
    }

    func testLeavesOutPowerThatCannotBeTrue() {
        func power(_ energies: [Double?]) -> [Double?] {
            report(energies.enumerated().map { index, energy in
                var one = step(Double(index), "Popup")
                one.use.cpuEnergy = energy
                return one
            }).steps.map(\.use.cpuEnergy)
        }
        XCTAssertEqual(power([0, 0, 0]), [nil, nil, nil])
        XCTAssertEqual(power([0, 3, nil]), [0, 3, nil])
        XCTAssertEqual(power([0, 3564, 0]), [nil, nil, nil])
        XCTAssertEqual(power([2, 3564]), [2, nil])
    }

    func testOpeningSomethingIsNotIdle() {
        let nothing = PerformanceReport.nothing
        XCTAssertTrue(PerformanceReport.belongsToNew("Popup", after: nothing))
        XCTAssertTrue(PerformanceReport.belongsToNew("Queue", after: "Popup"))
        XCTAssertFalse(PerformanceReport.belongsToNew(nothing, after: "Popup"))
        XCTAssertFalse(PerformanceReport.belongsToNew("Popup", after: "Popup"))
    }

    func testStaysShortEnoughToPaste() {
        let calm = (0..<300).map { step(Double($0), "Nothing") }
        XCTAssertLessThanOrEqual(report(calm).timeline.count, PerformanceReport.longestTimeline)
        XCTAssertEqual(report(calm).timeline.reduce(0) { $0 + $1.use.length }, 300, accuracy: 1e-6)
        let busy = (0..<300).map { step(Double($0), $0 % 2 == 0 ? "Nothing" : "Popup") }
        XCTAssertEqual(report(busy).timeline.count, PerformanceReport.longestTimeline)
    }

    func testLeavesOutTheUsersName() {
        XCTAssertFalse(report([]).text.contains("someone"))
    }
}
