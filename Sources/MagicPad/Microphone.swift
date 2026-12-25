import MagicPadCore

/// The input level of whichever microphone is currently selected.
final class Microphone: AudioLevel, @unchecked Sendable {
    init() { super.init(name: "microphone", direction: .input) }

    @MainActor
    func toggleMute(_ completion: @escaping @MainActor (Readout?) -> Void) {
        toggle { isOn in
            guard let isOn else { return completion(ControlKind.microphone.missing) }
            completion(isOn
                ? Readout(symbol: "mic.fill", text: "Microphone On")
                : Readout(symbol: "mic.slash.fill", text: "Microphone Off"))
        }
    }
}
