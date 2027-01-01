import AppKit
import MagicPadCore

/// Records nothing, and says that the graphics processor has a little to do.
@MainActor
final class PerformanceRecorder {
    static let shared = PerformanceRecorder()
    enum State: Equatable { case idle, recording, finishing, done(isShown: Bool), failed }

    let state = Live(State.idle), seconds = Live(0), loads = Live<[Double]>([])
    var scene: (() -> String?)?
    var onChange: ((State) -> Void)?, onShowFile: (() -> Void)?
    var settings: (() -> [(name: String, value: String)])?
    let isMeasuring = false
    static let shownLoads = 48
    private var timer: Timer?

    func start() {
        seconds.set(0)
        loads.set([])
        change(to: .recording)
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.seconds.set(self.seconds.value + 1)
                self.loads.set(self.loads.value + [[0.04, 0.05, 0.22, 0.31, 0.12, 0.06][self.seconds.value % 6]])
            }
        }
    }

    func stop() {
        timer?.invalidate()
        change(to: .finishing)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { MainActor.assumeIsolated { self.change(to: .done(isShown: true)) } }
    }

    func showFile() {}
    func moved(_ view: NSView, for time: Double, isLate: Bool) {}

    private func change(to new: State) {
        state.set(new)
        onChange?(new)
    }
}
