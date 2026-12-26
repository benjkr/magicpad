import AppKit

/// Small pictures of what is in other apps' windows, for Switch Apps.
///
/// macOS only gives them away if the user allows MagicPad to record the screen. Without that, the windows are drawings.
/// They are only taken while a finger goes through the apps, and never saved.
enum WindowPictures {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Capture = @convention(c) (Int32, UnsafeMutablePointer<UInt32>, UInt32, UInt32) -> Unmanaged<CFArray>?
    private static let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    private static let connection = dlsym(library, "SLSMainConnectionID").map { unsafeBitCast($0, to: Connection.self) }
    private static let capture = dlsym(library, "SLSHWCaptureWindowList").map { unsafeBitCast($0, to: Capture.self) }
    /// Without the resolution of a Retina screen, and also the parts that are off the screen.
    private static let options: UInt32 = 1 << 9 | 1 << 11

    static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }

    /// macOS only shows its question the first time.
    static func askForPermission() { CGRequestScreenCaptureAccess() }

    /// Takes a few milliseconds, also for windows below others. Apple's own way for this takes far longer. Nil if there
    /// is no picture.
    static func picture(of window: UInt32, fitting size: CGSize) -> CGImage? {
        guard window != 0, let connection, let capture else { return nil }
        var id = window
        guard let found = capture(connection(), &id, 1, options)?.takeRetainedValue() as? [AnyObject],
              let first = found.first, CFGetTypeID(first) == CGImage.typeID
        else { return nil }
        // The whole one would take megabytes for each window. This is twice as large as it is shown, for Retina screens.
        let image = first as! CGImage
        guard image.width > 1, image.height > 1 else { return nil }
        let scale = min(max(size.width * 2 / CGFloat(image.width), size.height * 2 / CGFloat(image.height)), 1)
        let width = Int((CGFloat(image.width) * scale).rounded(.up)), height = Int((CGFloat(image.height) * scale).rounded(.up))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
