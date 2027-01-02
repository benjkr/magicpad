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

    /// The largest one for `WindowPreview`, in pixels.
    private static let previewSize = CGSize(width: 1600, height: 1100)

    /// A small one that fills `size`, and a large one. Takes a few milliseconds, also for windows below others and in other spaces. Apple's own
    /// way for this takes far longer. Nil if there is no picture.
    static func pictures(of window: UInt32, fitting size: CGSize) -> (small: CGImage, large: CGImage)? {
        guard window != 0, let connection, let capture else { return nil }
        var id = window
        guard let found = capture(connection(), &id, 1, options)?.takeRetainedValue() as? [AnyObject],
              let first = found.first, CFGetTypeID(first) == CGImage.typeID
        else { return nil }
        let image = first as! CGImage
        guard image.width > 1, image.height > 1 else { return nil }
        let width = CGFloat(image.width), height = CGFloat(image.height)
        // Also if it needn't get smaller: macOS would only hand over what is in it once it is drawn, on the main thread.
        guard let large = scaled(image, by: min(previewSize.width / width, previewSize.height / height, 1)),
              // Twice as large as it is shown, for Retina screens.
              let small = scaled(image, by: min(max(size.width * 2 / width, size.height * 2 / height), 1)) else { return nil }
        return (small, large)
    }

    private static func scaled(_ image: CGImage, by scale: CGFloat) -> CGImage? {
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
