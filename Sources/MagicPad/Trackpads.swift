import CoreFoundation
import Darwin
import Dispatch
import IOKit
import MagicPadCore

/// Reads raw finger positions through Apple's private MultitouchSupport framework.
/// macOS has no public API for this outside an app's own windows. The framework has no
/// header either, so the signatures and offsets here are the community-documented ones.
enum Trackpads {
    /// Called on the main queue with an ID for the trackpad and the fingers touching it.
    static var onFrame: ((UInt, [Touch]) -> Void)?
    private(set) static var count = 0
    /// Physical size of each trackpad, by the same ID.
    private(set) static var sizes: [UInt: CGSize] = [:]

    private typealias Device = UnsafeMutableRawPointer
    private typealias FrameCallback =
        @convention(c) (Device?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
    private typealias CreateList = @convention(c) () -> UnsafeRawPointer?
    private typealias Register = @convention(c) (Device, FrameCallback) -> Void
    private typealias Start = @convention(c) (Device, Int32) -> Int32
    private typealias Stop = @convention(c) (Device) -> Int32
    private typealias GetSize =
        @convention(c) (Device, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32

    private static let library = dlopen(
        "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW)
    private static var devices: [Device] = []
    /// Owns `devices`. The previous list is kept as well, because a last callback can
    /// still be running on a trackpad that was just stopped.
    private static var lists: [CFArray] = []
    private static var hotplugPort: IONotificationPortRef?

    private static func symbol<T>(_ name: String, _ type: T.Type) -> T? {
        guard let library, let address = dlsym(library, name) else { return nil }
        return unsafeBitCast(address, to: type)
    }

    /// Starts listening, or starts over after a trackpad connects or the Mac wakes.
    static func restart() {
        guard let createList = symbol("MTDeviceCreateList", CreateList.self),
              let register = symbol("MTRegisterContactFrameCallback", Register.self),
              let unregister = symbol("MTUnregisterContactFrameCallback", Register.self),
              let start = symbol("MTDeviceStart", Start.self),
              let stop = symbol("MTDeviceStop", Stop.self),
              let getSize = symbol("MTDeviceGetSensorSurfaceDimensions", GetSize.self)
        else { return }

        for device in devices {
            unregister(device, frameCallback)
            _ = stop(device)
        }
        devices = []
        sizes = [:]

        if let pointer = createList() {
            let list = Unmanaged<CFArray>.fromOpaque(pointer).takeRetainedValue()
            lists = lists.suffix(1) + [list]
            for index in 0..<CFArrayGetCount(list) {
                guard let value = CFArrayGetValueAtIndex(list, index) else { continue }
                let device = Device(mutating: value)
                // Sizes are in 1/100 mm. This leaves out the Magic Mouse (taller than wide)
                // and the Touch Bar (a few mm tall).
                var width: Int32 = 0
                var height: Int32 = 0
                _ = getSize(device, &width, &height)
                guard width > height, height > 3000 else { continue }
                register(device, frameCallback)
                _ = start(device, 0)
                devices.append(device)
                sizes[UInt(bitPattern: device)] = CGSize(width: Int(width), height: Int(height))
            }
        }
        count = devices.count
    }

    /// Calls `handler` on the main queue whenever a trackpad connects.
    static func watchForNewTrackpads(_ handler: @escaping () -> Void) {
        onConnect = handler
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        hotplugPort = port
        IONotificationPortSetDispatchQueue(port, DispatchQueue.main)
        let callback: IOServiceMatchingCallback = { _, iterator in
            Trackpads.drain(iterator)
            Trackpads.onConnect?()
        }
        var iterator: io_iterator_t = 0
        IOServiceAddMatchingNotification(
            port, kIOFirstMatchNotification, IOServiceMatching("AppleMultitouchDevice"),
            callback, nil, &iterator)
        drain(iterator)
    }

    private static var onConnect: (() -> Void)?

    /// IOKit only sends the next notification once the iterator has been emptied.
    private static func drain(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 {
            IOObjectRelease(service)
        }
    }

    // Layout of one finger record.
    private static let recordSize = 96
    private static let idOffset = 16
    private static let stateOffset = 20
    private static let xOffset = 32
    private static let yOffset = 36
    /// 3 is touching down and 4 is touching. The other states are hovering or lifting off.
    private static let touchingStates: ClosedRange<Int32> = 3...4

    /// Runs on the framework's own thread.
    private static let frameCallback: FrameCallback = { device, records, count, _, _ in
        var touches: [Touch] = []
        if let records {
            for index in 0..<Int(count) {
                let record = UnsafeRawPointer(records) + index * Trackpads.recordSize
                let state = record.load(fromByteOffset: Trackpads.stateOffset, as: Int32.self)
                guard Trackpads.touchingStates.contains(state) else { continue }
                touches.append(Touch(
                    id: record.load(fromByteOffset: Trackpads.idOffset, as: Int32.self),
                    x: Double(record.load(fromByteOffset: Trackpads.xOffset, as: Float.self)),
                    y: Double(record.load(fromByteOffset: Trackpads.yOffset, as: Float.self))))
            }
        }
        let deviceID = UInt(bitPattern: device)
        let frame = touches
        DispatchQueue.main.async { Trackpads.onFrame?(deviceID, frame) }
        return 0
    }
}
