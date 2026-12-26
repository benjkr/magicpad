import MagicPadCore

/// What the popup says after a press or a swipe.
struct Readout: Equatable {
    /// The name of one of Apple's symbols.
    var symbol: String
    var text: String
}

/// What the controls on the trackpad change on the Mac.
enum ControlActions {
    private static let volume = SystemVolume()
    private static let brightness = DisplayBrightness()
    private static let keyboardLight = KeyboardLight()
    private static let microphone = Microphone()
    private static let nightShift = NightShift()
    private static let position = PlaybackPosition()

    /// The level that a slide on this control changes, or nil if it isn't a slider.
    static func level(of kind: ControlKind) -> LevelControl? {
        switch kind {
        case .volume: return volume
        case .brightness: return brightness
        case .keyboardLight: return keyboardLight
        case .microphone: return microphone
        case .nightShift: return nightShift
        case .position: return position
        default: return nil
        }
    }

    /// What a finger on this control goes through, or nil if it isn't for choosing.
    static func choices(of kind: ControlKind) -> AppSwitcher? { kind == .apps ? .shared : nil }

    /// Does what a tap or a press on this control does. Playing and pausing is not in here, because the
    /// popup shows that in its own way. Calls back on the main thread with what to show, or nil for
    /// nothing. Never makes the main thread wait.
    @MainActor
    static func press(_ kind: ControlKind, _ completion: @escaping @MainActor (Readout?) -> Void) {
        switch kind {
        case .microphone, .muteMicrophone: microphone.toggleMute(completion)
        case .nightShift: nightShift.toggle(completion)
        case .mute: volume.toggleMute(completion)
        case .darkMode: SystemActions.toggleDarkMode(completion)
        case .keepAwake: SystemActions.toggleKeepAwake(completion)
        case .lockScreen: SystemActions.lockScreen(completion)
        case .displayOff: SystemActions.turnDisplayOff(completion)
        case .missionControl: SystemActions.showMissionControl(completion)
        case .showDesktop: SystemActions.showDesktop(completion)
        case .screenshot: SystemActions.openScreenshotTools(completion)
        default: completion(nil)
        }
    }

    /// The same for a swipe. Changing songs is not in here either.
    @MainActor
    static func swipe(
        _ kind: ControlKind, _ skip: Skip, _ completion: @escaping @MainActor (Readout?) -> Void
    ) {
        switch kind {
        case .soundOutput: SoundOutput.go(skip, completion)
        default: completion(nil)
        }
    }

    /// Gets ready what would make the first use slow. `kinds` are the controls on the trackpad, and this
    /// is called again whenever they change.
    @MainActor
    static func prepare(_ kinds: Set<ControlKind>) {
        if kinds.contains(.apps) { AppSwitcher.shared.start() }
        if kinds.contains(.queue) { SongQueue.shared.start() } else { SongQueue.shared.stop() }
    }
}
