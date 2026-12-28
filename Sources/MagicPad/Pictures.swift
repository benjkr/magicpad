import CoreGraphics
import Foundation

/// Opens pictures that come from somewhere else, like covers, in a program of its own that is shut in: see `Sources/MagicPadPictures`.
/// MagicPad itself never does that, because it may see the screen and control other apps.
final class Pictures: @unchecked Sendable {
    static let shared = Pictures()

    private let lock = NSLock()
    private var helper: Helper?

    /// With its longer side at most `side` pixels long. Nil if that is no picture. Waits for it, a few milliseconds for most covers.
    func picture(from data: Data, side: Int) -> CGImage? {
        guard !data.isEmpty, data.count <= 30_000_000 else { return nil }
        return lock.withLock {
            if helper == nil { helper = Helper(Bundle.main.bundlePath + "/Contents/Helpers/MagicPadPictures") }
            let most = side * side * 4 + 8
            guard let answer = helper?.askForData(Data("\(data.count) \(side)\n".utf8) + data, timeout: 2000, most: most) else {
                // Whatever this picture did to it, the next one gets a new one.
                helper?.stop()
                helper = nil
                return nil
            }
            return Self.picture(from: answer, side: side)
        }
    }

    /// The answer could come from someone who got into that program, so nothing in it is taken for granted.
    private static func picture(from answer: Data, side: Int) -> CGImage? {
        guard answer.count > 8 else { return nil }
        let numbers = [UInt8](answer.prefix(8)).map(Int.init)
        func number(_ start: Int) -> Int { (0..<4).reduce(0) { $0 | numbers[start + $1] << ($1 * 8) } }
        let width = number(0), height = number(4)
        guard (1...side).contains(width), (1...side).contains(height), answer.count == 8 + width * height * 4,
              let space = CGColorSpace(name: CGColorSpace.sRGB), let provider = CGDataProvider(data: answer.dropFirst(8) as CFData)
        else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil,
            shouldInterpolate: true, intent: .defaultIntent)
    }
}
