import CoreGraphics
import Darwin
import Foundation
import ImageIO

// Opens pictures for MagicPad. Covers come from the internet and from any app or website that plays something, and a flaw in the code that opens
// them could let someone in. So that happens here: this program has another name than MagicPad, so it has none of its permissions, and shuts itself
// in before it reads the first one. MagicPad only gets plain colors back.
//
// Each question is a line with two numbers, how many bytes follow and how large the picture may be, and then the bytes. The answer is a line with
// the number of bytes that follow, and then the width, the height and the pixels. It is 0 if that is no picture.

/// Everything is forbidden. What is open already, which is the way to MagicPad, stays open.
func shutIn() -> Bool {
    typealias Start = @convention(c) (UnsafePointer<CChar>, UInt64, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32
    guard let start = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "sandbox_init").map({ unsafeBitCast($0, to: Start.self) }) else { return false }
    return start("(version 1)(deny default)", 0, nil) == 0
}

/// What covers are made of. macOS can open many more, and rarely used ones are where flaws hide.
let known: Set<String> = [
    "public.jpeg", "public.png", "public.tiff", "public.heic", "public.heif", "org.webmproject.webp", "com.compuserve.gif",
]

func pixels(of data: Data, side: Int) -> Data? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source) as String?, known.contains(type),
          let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let wide = facts[kCGImagePropertyPixelWidth] as? Int, let high = facts[kCGImagePropertyPixelHeight] as? Int,
          (1...12000).contains(wide), (1...12000).contains(high)
    else { return nil }
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: side,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary), let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    guard let drawn = context.data else { return nil }
    var answer = Data()
    for number in [image.width, image.height] { withUnsafeBytes(of: UInt32(number).littleEndian) { answer.append(contentsOf: $0) } }
    answer.append(drawn.assumingMemoryBound(to: UInt8.self), count: image.width * image.height * 4)
    return answer
}

/// Uses everything once, because macOS gets it ready the first time, and nothing can be fetched any more after that.
func warmUp() {
    guard let space = CGColorSpace(name: CGColorSpace.displayP3),
          let context = CGContext(
            data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
          let image = context.makeImage()
    else { return }
    for type in ["public.jpeg", "public.png", "public.tiff", "com.compuserve.gif"] {
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, type as CFString, 1, nil) else { continue }
        CGImageDestinationAddImage(target, image, nil)
        if CGImageDestinationFinalize(target) { _ = pixels(of: data as Data, side: 8) }
    }
}

func receive(_ count: Int) -> Data? {
    var data = Data()
    while data.count < count {
        guard let part = try? FileHandle.standardInput.read(upToCount: count - data.count), !part.isEmpty else { return nil }
        data += part
    }
    return data
}

func line() -> String? {
    var text = ""
    while text.count < 40, let letter = receive(1)?.first {
        if letter == UInt8(ascii: "\n") { return text }
        text.unicodeScalars.append(UnicodeScalar(letter))
    }
    return nil
}

warmUp()
guard shutIn() else { exit(1) }
#if ATTACK
attack()
#endif
while let numbers = line()?.split(separator: " ").compactMap({ Int($0) }), numbers.count == 2, (0...30_000_000).contains(numbers[0]),
      (1...2000).contains(numbers[1]), let data = receive(numbers[0]) {
    let answer = autoreleasepool { pixels(of: data, side: numbers[1]) } ?? Data()
    guard (try? FileHandle.standardOutput.write(contentsOf: Data("\(answer.count)\n".utf8) + answer)) != nil else { break }
}
