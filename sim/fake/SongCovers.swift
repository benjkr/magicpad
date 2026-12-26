import AppKit

/// Drawn covers. They are there at once.
final class SongCovers: @unchecked Sendable {
    static let shared = SongCovers()
    struct Cover {
        let image: CGImage
        let glow: CGImage?
    }
    @MainActor var onCover: ((String) -> Void)?
    private var covers: [String: Cover] = [:]

    func want(_ songs: [String]) {}
    func cover(of song: String) -> Cover? {
        if let cover = covers[song] { return cover }
        guard let number = song.split(separator: ":").last.flatMap({ Int($0) }) else { return nil }
        let image = Self.draw(number), cover = Cover(image: image, glow: NowPlaying.glow(of: image))
        covers[song] = cover
        return cover
    }

    private static func draw(_ number: Int) -> CGImage {
        let size = 160.0, space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(
            data: nil, width: 160, height: 160, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        /// Hues that are far apart for songs next to each other.
        func color(_ turn: Double, _ strength: Double, _ light: Double, _ alpha: Double = 1) -> CGColor {
            let hue = (Double(number) * 0.381966 + 0.93 + turn).truncatingRemainder(dividingBy: 1)
            return NSColor(colorSpace: .sRGB, hue: hue, saturation: strength, brightness: light, alpha: alpha).cgColor
        }
        let sky = CGGradient(colorsSpace: space, colors: [color(0.08, 0.75, 0.95), color(0, 0.85, 0.35)] as CFArray, locations: [0, 1])!
        context.drawLinearGradient(sky, start: .zero, end: CGPoint(x: size * 0.3, y: size), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        switch number % 5 {
        case 0:
            context.setFillColor(color(0.12, 0.3, 1))
            context.fillEllipse(in: CGRect(x: 48, y: 56, width: 64, height: 64))
            for step in 0..<3 {
                context.setFillColor(color(-0.03 * Double(step), 0.8, 0.5 - 0.14 * Double(step)))
                context.move(to: .zero)
                for x in stride(from: 0.0, through: size, by: 4) { context.addLine(to: CGPoint(x: x, y: 70 - Double(step) * 22 + sin(x / 24 + Double(step) * 2) * 9)) }
                context.addLine(to: CGPoint(x: size, y: 0))
                context.fillPath()
            }
        case 1:
            for petal in 0..<12 {
                context.saveGState()
                context.translateBy(x: 80, y: 80)
                context.rotate(by: Double(petal) * .pi / 6)
                context.setFillColor(color(petal % 2 == 0 ? 0.5 : 0.45, 0.6, 1, 0.9))
                context.fillEllipse(in: CGRect(x: -10, y: 16, width: 20, height: 50))
                context.restoreGState()
            }
        case 2:
            for ring in 0..<7 {
                context.setStrokeColor(color(Double(ring) * 0.06, 0.7, 1))
                context.setLineWidth(5)
                context.strokeEllipse(in: CGRect(x: 10, y: 10, width: 140, height: 140).insetBy(dx: Double(ring) * 10, dy: Double(ring) * 10))
            }
        case 3:
            for (index, x) in [30.0, 118, 74].enumerated() {
                context.setFillColor(color(0.3 + 0.05 * Double(index), 0.5, 0.85 - 0.22 * Double(index)))
                context.addLines(between: [CGPoint(x: x - 46, y: 0), CGPoint(x: x, y: 88 + 20 * Double(index)), CGPoint(x: x + 46, y: 0)])
                context.fillPath()
            }
        default:
            for row in 0..<6 {
                for column in 0..<6 {
                    let far = hypot(Double(row) - 2.5, Double(column) - 2.5) / 3.6, radius = 10 * (1 - far * 0.8)
                    context.setFillColor(far < 0.4 ? color(0.5, 0.8, 1) : color(0, 0.1, 1))
                    context.fillEllipse(in: CGRect(x: 20 + Double(column) * 24 - radius, y: 20 + Double(row) * 24 - radius, width: 2 * radius, height: 2 * radius))
                }
            }
        }
        return context.makeImage()!
    }
}
