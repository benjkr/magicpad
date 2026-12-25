import MagicPadCore

/// Volume of whichever output (speakers, headphones) is currently selected.
final class SystemVolume: AudioLevel, @unchecked Sendable {
    init() { super.init(name: "volume", direction: .output) }

    @MainActor
    func toggleMute(_ completion: @escaping @MainActor (Readout?) -> Void) {
        toggle { isOn in
            guard let isOn else { return completion(ControlKind.mute.missing) }
            completion(isOn
                ? Readout(symbol: "speaker.wave.3.fill", text: "Sound On")
                : Readout(symbol: "speaker.slash.fill", text: "Sound Off"))
        }
    }
}
