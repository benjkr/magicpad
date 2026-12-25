import Dispatch
import MagicPadCore

/// Which speakers or headphones play the sound.
enum SoundOutput {
    private static let queue = DispatchQueue(label: "MagicPad.output", qos: .userInteractive)

    /// Goes to the next or previous one and calls back with its name.
    @MainActor
    static func go(_ skip: Skip, _ completion: @escaping @MainActor (Readout?) -> Void) {
        queue.async {
            let device = go(skip)
            let readout = device.map { Readout(symbol: $0.symbol, text: $0.name) }
                ?? Readout(symbol: "speaker.slash.fill", text: "No Sound Output")
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(readout) } }
        }
    }

    /// Returns the one that is selected afterwards.
    private static func go(_ skip: Skip) -> AudioDevice? {
        let outputs = AudioDevice.outputs
        let current = AudioDevice.current(.output)
        guard !outputs.isEmpty else { return current }
        let next: AudioDevice
        if let index = outputs.firstIndex(where: { $0.id == current?.id }) {
            next = outputs[(index + (skip == .next ? 1 : outputs.count - 1)) % outputs.count]
        } else {
            next = skip == .next ? outputs[0] : outputs[outputs.count - 1]
        }
        return next.id == current?.id || next.select() ? next : current
    }
}
