import AppKit
import ImageIO

/// The song or video that is playing, as the popup shows it.
struct Song {
    /// Changes with the song, and once more when its cover arrives.
    let id: String
    let title: String
    let artist: String
    /// Without one, the icon of the app that plays it.
    let cover: CGImage?
    /// The colors of the cover, without any shapes. Clear at the top.
    let glow: CGImage?
}

/// Made-up songs with drawn covers.
final class NowPlaying: @unchecked Sendable {
    static let shared = NowPlaying()
    var number: Int? = 0
    /// The song is known, but not its cover: the player's icon is shown.
    var isLate = false
    /// Instead of the names of the songs.
    var title: String?
    private lazy var songs: [Song] = ([("Night Drive", "The Paper Moons", 0), ("Golden Hour Letters", "Ada Fields", 1)] as [(String, String, Int)]).map { title, artist, look in
        let cover = Self.drawCover(look)
        return Song(id: title, title: title, artist: artist, cover: cover, glow: Self.glow(of: cover))
    }

    func start() {}
    func look(_ completion: @escaping @MainActor (Song?) -> Void) {
        var song = number.map { songs[$0 % songs.count] }
        if let title, let known = song {
            song = Song(id: known.id, title: title, artist: known.artist, cover: known.cover, glow: known.glow)
        }
        if isLate, let known = song {
            var frame = CGRect(x: 0, y: 0, width: 256, height: 256)
            let icon = NSWorkspace.shared.icon(forFile: "/System/Applications/Music.app").cgImage(forProposedRect: &frame, context: nil, hints: nil)
            song = Song(id: known.id + " late", title: known.title, artist: known.artist, cover: icon, glow: icon.flatMap(Self.glow))
        }
        DispatchQueue.main.async { MainActor.assumeIsolated { completion(song) } }
    }

    private static func drawCover(_ look: Int) -> CGImage {
        let side = 480.0, space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: 480, height: 480, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        func color(_ hex: Int, _ alpha: Double = 1) -> CGColor {
            CGColor(srgbRed: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: alpha)
        }
        let colors: [Int] = look == 0 ? [0x1B0B4B, 0x8E2DE2, 0xFF5F6D, 0xFFC371] : [0x0B486B, 0x3B8D99, 0xF5AF19, 0xF12711]
        let sky = CGGradient(colorsSpace: space, colors: colors.map { color($0) } as CFArray, locations: [0, 0.45, 0.8, 1])!
        context.drawLinearGradient(sky, start: CGPoint(x: 0, y: side), end: CGPoint(x: 0, y: side * 0.25), options: .drawsAfterEndLocation)
        context.setFillColor(color(look == 0 ? 0xFFF1C9 : 0xFFE27A))
        context.fillEllipse(in: look == 0 ? CGRect(x: 160, y: 170, width: 160, height: 160) : CGRect(x: 250, y: 250, width: 120, height: 120))
        let hills: [Int] = look == 0 ? [0x5B1A6E, 0x2B0B45, 0x12031F] : [0xA8481C, 0x5E2A1E, 0x1E1418]
        for (index, hill) in hills.enumerated() {
            context.setFillColor(color(hill))
            context.move(to: .zero)
            for x in stride(from: 0.0, through: side, by: 8) {
                let wave = sin(x / (70 - Double(index) * 12) + Double(index * 2 + look)) * (34 - Double(index) * 6)
                context.addLine(to: CGPoint(x: x, y: 190 - Double(index) * 62 + wave))
            }
            context.addLine(to: CGPoint(x: side, y: 0))
            context.fillPath()
        }
        return context.makeImage()!
    }

    // MARK: Pictures

    /// Mixes the colors from all over the picture, until no shapes are left.
    static func glow(of image: CGImage) -> CGImage? {
        let side = 8, width = 96, height = 48
        guard let few = context(side, side), let many = context(width, height, isClear: true) else { return nil }
        few.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let source = few.data?.bindMemory(to: UInt8.self, capacity: few.bytesPerRow * side),
              let target = many.data?.bindMemory(to: UInt8.self, capacity: many.bytesPerRow * height)
        else { return nil }
        let colors: [SIMD3<Double>] = (0..<side * side).map { place in
            let pixel = source + place / side * few.bytesPerRow + place % side * 4
            let color = SIMD3(Double(pixel[0]), Double(pixel[1]), Double(pixel[2])) / 255
            // Mixing makes colors dull. And white text has to stay readable on them.
            let gray = (color * SIMD3(0.3, 0.59, 0.11)).sum()
            let strong = (gray + (color - gray) * 1.6).clamped(lowerBound: .zero, upperBound: .one)
            return strong * min(1, 0.75 / max(strong.max(), 0.01))
        }
        /// How much each of the few counts at a place from 0 to 1.
        func shares(_ place: Double) -> [Double] {
            let all = (0..<side).map { exp(-pow((place * Double(side) - Double($0) - 0.5) / 1.15, 2) / 2) }
            let sum = all.reduce(0, +)
            return all.map { $0 / sum }
        }
        let columns = (0..<width).map { shares((Double($0) + 0.5) / Double(width)) }
        for y in 0..<height {
            let down = (Double(y) + 0.5) / Double(height)
            let rows = shares(down)
            let mixed = (0..<side).map { column in
                (0..<side).reduce(SIMD3<Double>.zero) { $0 + colors[$1 * side + column] * rows[$1] }
            }
            // Starts below the notch, which is black.
            let rise = min(max((down - 0.25) / 0.75, 0), 1), strength = 0.9 * rise * rise * (3 - 2 * rise)
            for x in 0..<width {
                let color = (0..<side).reduce(SIMD3<Double>.zero) { $0 + mixed[$1] * columns[x][$1] } * strength
                let pixel = target + y * many.bytesPerRow + x * 4
                for part in 0..<3 { pixel[part] = UInt8(color[part] * 255) }
                pixel[3] = UInt8(strength * 255)
            }
        }
        return many.makeImage()
    }

    private static func context(_ width: Int, _ height: Int, isClear: Bool = false) -> CGContext? {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: (isClear ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)
        context?.interpolationQuality = .high
        return context
    }
}
