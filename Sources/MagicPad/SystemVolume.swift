import AudioToolbox
import CoreAudio

/// Volume of whichever output (speakers, headphones) is currently selected.
enum SystemVolume {
    /// nil when the output has no volume control, as with many HDMI displays.
    static var level: Double? {
        guard let device = outputDevice, isSettable(device, volumeAddress) else { return nil }
        var address = volumeAddress
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr
        else { return nil }
        return Double(value)
    }

    static func set(_ level: Double) {
        guard let device = outputDevice else { return }
        var address = volumeAddress
        var value = Float32(level)
        AudioObjectSetPropertyData(
            device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
        if level > 0 { unmute(device) }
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
