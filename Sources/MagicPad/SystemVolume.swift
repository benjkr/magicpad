import AudioToolbox
import CoreAudio
import Foundation

/// Volume of whichever output (speakers, headphones) is currently selected.
///
/// Every call to the audio system can take milliseconds, about as long as the time between two
/// reports from the trackpad. So changes are made in the background, and a new one replaces
/// one that is still waiting: the volume can never lag behind by more than one change.
final class SystemVolume: @unchecked Sendable {
    private let queue = DispatchQueue(label: "MagicPad.volume", qos: .userInteractive)
    private let lock = NSLock()
    /// The level that is waiting to be set.
    private var wanted: Double?
    /// Only used on the queue.
    private var mayBeMuted = true

    /// Call this when a slide begins. Returns the current level, or nil when the output has no volume
    /// control, as with many HDMI displays.
    func begin() -> Double? {
        // This also waits for the last change of the previous slide.
        queue.sync {
            mayBeMuted = true
            return Self.level
        }
    }

    /// Returns immediately.
    func set(_ level: Double) {
        let isFirst = lock.withLock {
            defer { wanted = level }
            return wanted == nil
        }
        if isFirst { queue.async { self.apply() } }
    }

    private func apply() {
        let next = lock.withLock {
            defer { wanted = nil }
            return wanted
        }
        guard let level = next, let device = Self.outputDevice else { return }
        Self.set(level, on: device)
        if level == 0 {
            // Some outputs mute themselves there.
            mayBeMuted = true
        } else if mayBeMuted {
            Self.unmute(device)
            mayBeMuted = false
        }
    }

    private static var level: Double? {
        guard let device = outputDevice, isSettable(device, volumeAddress) else { return nil }
        var address = volumeAddress
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr
        else { return nil }
        return Double(value)
    }

    private static func set(_ level: Double, on device: AudioObjectID) {
        var address = volumeAddress
        var value = Float32(level)
        AudioObjectSetPropertyData(
            device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
    }

    private static func unmute(_ device: AudioObjectID) {
        guard isSettable(device, muteAddress) else { return }
        var address = muteAddress
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &muted) == noErr,
              muted != 0 else { return }
        muted = 0
        AudioObjectSetPropertyData(device, &address, 0, nil, size, &muted)
    }

    private static let volumeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain)

    private static let muteAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyMute,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain)

    private static var outputDevice: AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != AudioObjectID(kAudioObjectUnknown) ? device : nil
    }

    private static func isSettable(
        _ device: AudioObjectID, _ propertyAddress: AudioObjectPropertyAddress
    ) -> Bool {
        var address = propertyAddress
        guard AudioObjectHasProperty(device, &address) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(device, &address, &settable) == noErr
            && settable.boolValue
    }
}
