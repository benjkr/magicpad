import AppKit

extension NSScreen {
    /// The cutout for the camera, in the coordinates of all screens. Nil if this screen has none.
    var notch: CGRect? {
        #if DEV_BUILD
        // The test Mac has none, so there it can be pretended: defaults write <app> notch -array 185 32
        if let size = UserDefaults.standard.array(forKey: "notch") as? [Double], size.count == 2 {
            return CGRect(x: frame.midX - size[0] / 2, y: frame.maxY - size[1], width: size[0], height: size[1])
        }
        #endif
        guard safeAreaInsets.top > 0, let left = auxiliaryTopLeftArea, let right = auxiliaryTopRightArea,
              left.width + right.width < frame.width
        else { return nil }
        return CGRect(
            x: frame.minX + left.width, y: frame.maxY - safeAreaInsets.top,
            width: frame.width - left.width - right.width, height: safeAreaInsets.top)
    }
}

/// The black shape that comes out of the notch. At the top it curves into the edge of the screen, like the notch.
@MainActor
final class NotchBody {
    private static let ear: CGFloat = 8

    /// What goes behind everything on the popup.
    let back = CALayer()
    /// A line of light that shows where it ends on something black. Goes in front.
    let rim = CALayer()
    private let fill = CALayer()
    private let ears = [CALayer(), CALayer()]
    private let shade = CAGradientLayer()

    init(notch: CGSize) {
        fill.backgroundColor = .black
        fill.shadowRadius = 16
        fill.shadowOffset = CGSize(width: 0, height: 7)
        fill.shadowOpacity = 0.45
        back.addSublayer(fill)
        for (ear, isLeft) in zip(ears, [true, false]) {
            ear.contents = Self.earPicture(isLeft: isLeft)
            ear.anchorPoint = CGPoint(x: isLeft ? 1 : 0, y: 0)
            back.addSublayer(ear)
        }
        rim.borderWidth = 1
        rim.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        for layer in [fill, rim] {
            layer.anchorPoint = CGPoint(x: 0.5, y: 0)
            layer.cornerCurve = .continuous
            layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        }
        // Not next to the notch, which has no such line.
        shade.colors = [NSColor.clear.cgColor, NSColor.black.cgColor]
        shade.startPoint = CGPoint(x: 0.5, y: 0)
        shade.endPoint = CGPoint(x: 0.5, y: 1)
        shade.locations = [NSNumber(value: Double(notch.height * 0.5 / 400)), NSNumber(value: Double((notch.height + 6) / 400))]
        shade.frame = CGRect(x: 0, y: 0, width: 1000, height: 400)
        rim.mask = shade
    }

    func move(to frame: CGRect, radius: CGFloat, with motion: Motion?) {
        fill.move(to: frame, radius: radius, with: motion)
        rim.move(to: frame, radius: radius, with: motion)
        // They overlap a little, so that no line is left between them.
        ears[0].move(
            to: CGRect(x: frame.minX - Self.ear, y: 0, width: Self.ear + 0.5, height: Self.ear), with: motion)
        ears[1].move(to: CGRect(x: frame.maxX - 0.5, y: 0, width: Self.ear + 0.5, height: Self.ear), with: motion)
    }

    /// What is left of a square when a quarter of a circle is cut out of it.
    private static func earPicture(isLeft: Bool) -> CGImage? {
        let side = 64
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let square = CGRect(x: 0, y: 0, width: side, height: side)
        context.setFillColor(.black)
        context.fill(square)
        context.setBlendMode(.clear)
        context.fillEllipse(in: CGRect(x: isLeft ? -side : 0, y: -side, width: 2 * side, height: 2 * side))
        return context.makeImage()
    }
}
