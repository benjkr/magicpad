import AudioToolbox
import CoreAudio
import Foundation

/// Speakers, headphones or a microphone. A headset is two of these, one for each direction.
struct AudioDevice {
    enum Direction {
        case output, input

        fileprivate var scope: AudioObjectPropertyScope {
            self == .output ? kAudioDevicePropertyScopeOutput : kAudioDevicePropertyScopeInput
        }

        fileprivate var selected: AudioObjectPropertySelector {
            self == .output ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice
        }
    }

    let id: AudioObjectID
    let direction: Direction

    /// The one that is currently selected.
    static func current(_ direction: Direction) -> AudioDevice? {
        guard let id: AudioObjectID = system.number(direction.selected), id != kAudioObjectUnknown else { return nil }
        return AudioDevice(id: id, direction: direction)
    }

    // MARK: Level

    /// Nil when it can't be changed, as with many HDMI displays.
    var level: Double? {
        guard canChange(Self.level) else { return nil }
        return (number(Self.level) as Float32?).map(Double.init)
    }

    @discardableResult
    func setLevel(_ level: Double) -> Bool { set(Self.level, to: Float32(level)) }

    /// Nil when it has no mute of its own.
    var isMuted: Bool? {
        guard canChange(kAudioDevicePropertyMute) else { return nil }
        return (number(kAudioDevicePropertyMute) as UInt32?).map { $0 != 0 }
    }

    @discardableResult
    func setMuted(_ isMuted: Bool) -> Bool { set(kAudioDevicePropertyMute, to: UInt32(isMuted ? 1 : 0)) }

    private static let level = kAudioHardwareServiceDeviceProperty_VirtualMainVolume

    // MARK: Outputs

    /// The outputs that Control Center shows, always in the same order.
    static var outputs: [AudioDevice] {
        system.numbers(kAudioHardwarePropertyDevices)
            .map { AudioDevice(id: $0, direction: .output) }
            .filter { device in
                !device.streams.isEmpty && device.number(kAudioDevicePropertyDeviceCanBeDefaultDevice) == UInt32(1)
                    && device.number(kAudioDevicePropertyIsHidden, in: kAudioObjectPropertyScopeGlobal) != UInt32(1)
            }
            .map { (device: $0, isBuiltIn: $0.isBuiltIn, name: $0.name, uid: $0.uid) }
            .sorted {
                if $0.isBuiltIn != $1.isBuiltIn { return $0.isBuiltIn }
                let order = $0.name.localizedStandardCompare($1.name)
                return order == .orderedSame ? $0.uid < $1.uid : order == .orderedAscending
            }
            .map(\.device)
    }

    /// Makes this the selected output, also for alert sounds. Control Center does the same.
    func select() -> Bool {
        let system = Self.system, scope = kAudioObjectPropertyScopeGlobal
        guard system.set(kAudioHardwarePropertyDefaultOutputDevice, to: id, in: scope) else { return false }
        _ = system.set(kAudioHardwarePropertyDefaultSystemOutputDevice, to: id, in: scope)
        return true
    }

    /// As in Control Center, which calls what is built in by what it is, like "Speakers".
    var name: String { (isBuiltIn ? sourceName : nil) ?? text(kAudioObjectPropertyName) ?? "Unknown" }

    /// Stays the same when it is connected again, unlike `id`.
    var uid: String { text(kAudioDevicePropertyDeviceUID) ?? "" }

    var symbol: String {
        let isHeadphones = source == Self.headphones
            || streams.contains {
                AudioDevice(id: $0, direction: direction)
                    .number(kAudioStreamPropertyTerminalType, in: kAudioObjectPropertyScopeGlobal)
                    == UInt32(kAudioStreamTerminalTypeHeadphones)
            }
        if isHeadphones { return "headphones" }
        switch connection {
        case kAudioDeviceTransportTypeBuiltIn: return name.contains("MacBook") ? "laptopcomputer" : "hifispeaker.fill"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "headphones"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "display"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        default: return "hifispeaker.fill"
        }
    }

    private var connection: UInt32? { number(kAudioDevicePropertyTransportType, in: kAudioObjectPropertyScopeGlobal) }
    private var isBuiltIn: Bool { connection == kAudioDeviceTransportTypeBuiltIn }

    /// What makes the sound in a built-in output.
    private var source: UInt32? { number(kAudioDevicePropertyDataSource) }
    /// 'hdpn'
    private static let headphones: UInt32 = 0x6864_706e

    private var sourceName: String? {
        guard var source else { return nil }
        var address = address(kAudioDevicePropertyDataSourceNameForIDCFString, nil)
        var name: Unmanaged<CFString>?
        let status = withUnsafeMutablePointer(to: &source) { source in
            withUnsafeMutablePointer(to: &name) { name in
                var question = AudioValueTranslation(
                    mInputData: source, mInputDataSize: UInt32(MemoryLayout<UInt32>.size),
                    mOutputData: name, mOutputDataSize: UInt32(MemoryLayout<Unmanaged<CFString>?>.size))
                var size = UInt32(MemoryLayout<AudioValueTranslation>.size)
                return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &question)
            }
        }
        guard status == noErr, let name = name?.takeRetainedValue() as String?, !name.isEmpty else { return nil }
        return name
    }

    private var streams: [AudioObjectID] { numbers(kAudioDevicePropertyStreams, in: direction.scope) }

    // MARK: Properties

    private static let system = AudioDevice(id: AudioObjectID(kAudioObjectSystemObject), direction: .output)

    private func address(
        _ property: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope?
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: property, mScope: scope ?? direction.scope, mElement: kAudioObjectPropertyElementMain)
    }

    private func canChange(_ property: AudioObjectPropertySelector) -> Bool {
        var address = address(property, nil)
        guard AudioObjectHasProperty(id, &address) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(id, &address, &settable) == noErr && settable.boolValue
    }

    private func number<T: Numeric>(
        _ property: AudioObjectPropertySelector, in scope: AudioObjectPropertyScope? = nil
    ) -> T? {
        var address = address(property, scope)
        var value: T = 0
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutableBytes(of: &value) {
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0.baseAddress!)
        }
        return status == noErr ? value : nil
    }

    private func set<T: Numeric>(
        _ property: AudioObjectPropertySelector, to value: T, in scope: AudioObjectPropertyScope? = nil
    ) -> Bool {
        var address = address(property, scope)
        return withUnsafeBytes(of: value) {
            AudioObjectSetPropertyData(id, &address, 0, nil, UInt32($0.count), $0.baseAddress!)
        } == noErr
    }

    private func numbers(
        _ property: AudioObjectPropertySelector, in scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> [AudioObjectID] {
        var address = address(property, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var values = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &values) == noErr else { return [] }
        // There can be fewer by now.
        return Array(values.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private func text(_ property: AudioObjectPropertySelector) -> String? {
        var address = address(property, kAudioObjectPropertyScopeGlobal)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}

/// The level of the speakers or the microphone that is currently selected.
///
/// This only changes settings, and never listens to a microphone. That is why macOS doesn't ask for permission.
class AudioLevel: LevelControl, @unchecked Sendable {
    private let direction: AudioDevice.Direction
    private var mayBeMuted = true

    init(name: String, direction: AudioDevice.Direction) {
        self.direction = direction
        super.init(name: name)
    }

    override func read() -> Double? {
        mayBeMuted = true
        return AudioDevice.current(direction)?.level
    }

    override func write(_ level: Double) {
        guard let device = AudioDevice.current(direction) else { return }
        device.setLevel(level)
        if level == 0 {
            // Some outputs mute themselves there.
            mayBeMuted = true
        } else if mayBeMuted {
            if device.isMuted == true { device.setMuted(false) }
            mayBeMuted = false
        }
    }

    /// Calls back on the main thread with whether it is on now, or nil if it can't be turned off.
    final func toggle(_ completion: @escaping @MainActor (Bool?) -> Void) {
        perform { [self] in
            let isOn = AudioDevice.current(direction).flatMap(toggle)
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(isOn) } }
        }
    }

    private func toggle(_ device: AudioDevice) -> Bool? {
        mayBeMuted = true
        let level = device.level, isMuted = device.isMuted
        guard level != nil || isMuted != nil else { return nil }

        // At the very bottom it is as good as off, however it got there.
        let isAtBottom = level.map { $0 < 0.005 } ?? false
        if isMuted == true || isAtBottom {
            if isMuted == true { device.setMuted(false) }
            if isAtBottom { device.setLevel(oldLevel(of: device) ?? 0.5) }
            return true
        }
        if isMuted == nil || !device.setMuted(true) {
            guard let level else { return nil }
            remember(level, of: device)
            device.setLevel(0)
        }
        return false
    }

    // MARK: Without a mute

    // Saved, because it can stay off for longer than MagicPad runs.
    private static let key = "levelsBeforeMuting"

    private func name(_ device: AudioDevice) -> String { "\(direction) \(device.uid)" }

    private func remember(_ level: Double, of device: AudioDevice) {
        var levels = UserDefaults.standard.dictionary(forKey: Self.key) ?? [:]
        levels[name(device)] = level
        UserDefaults.standard.set(levels, forKey: Self.key)
    }

    private func oldLevel(of device: AudioDevice) -> Double? {
        UserDefaults.standard.dictionary(forKey: Self.key)?[name(device)] as? Double
    }
}
