import AppKit

/// A small picture of a window with its title below. Without one, it is a drawing with the icon of its app, see
/// `WindowPictures`.
final class WindowCard: CALayer {
    static let size = CGSize(width: 112, height: 60), titleHeight: CGFloat = 17
    let picture = CALayer()
    /// Its number.
    let window: UInt32

    init(_ window: AppWindows.Window, icon: CGImage?, in cell: CGSize, isDark: Bool, scale: CGFloat) {
        self.window = window.id
        super.init()
        let ink = isDark ? NSColor.white : .black
        bounds.size = cell

        // As large as fits, but always recognizable as a window.
        let room = CGSize(width: min(Self.size.width, cell.width - 20), height: Self.size.height)
        let shape = window.size.width > 0 && window.size.height > 0 ? min(max(window.size.width / window.size.height, 0.7), 2) : 1.5
        let size = shape > room.width / room.height
            ? CGSize(width: room.width, height: (room.width / shape).rounded())
            : CGSize(width: (room.height * shape).rounded(), height: room.height)
        let frame = picture
        frame.frame = CGRect(
            x: ((cell.width - size.width) / 2).rounded(), y: 34 + ((room.height - size.height) / 2).rounded(),
            width: size.width, height: size.height)
        frame.cornerRadius = 7
        frame.cornerCurve = .continuous
        frame.masksToBounds = true
        frame.backgroundColor = (isDark ? NSColor(white: 0.16, alpha: 0.72) : NSColor(white: 1, alpha: 0.72)).cgColor
        frame.borderWidth = 1
        frame.borderColor = ink.withAlphaComponent(isDark ? 0.34 : 0.22).cgColor
        let bar = CALayer()
        bar.frame = CGRect(x: 0, y: size.height - 11, width: size.width, height: 11)
        bar.backgroundColor = ink.withAlphaComponent(isDark ? 0.13 : 0.08).cgColor
        frame.addSublayer(bar)
        for (index, color) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
            let dot = CALayer()
            dot.frame = CGRect(x: 6 + CGFloat(index) * 6, y: 3.5, width: 4, height: 4)
            dot.cornerRadius = 2
            dot.backgroundColor = color.cgColor
            bar.addSublayer(dot)
        }
        let image = CALayer(), side: CGFloat = 28
        image.frame = CGRect(x: (size.width - side) / 2, y: (size.height - 11 - side) / 2, width: side, height: side)
        image.contents = icon
        image.contentsGravity = .resizeAspect
        image.minificationFilter = .trilinear
        frame.addSublayer(image)
        // In the Dock.
        if window.isMinimized { frame.opacity = 0.45 }
        addSublayer(frame)

        let title = CATextLayer()
        title.frame = CGRect(x: 9, y: 10, width: cell.width - 18, height: Self.titleHeight)
        title.string = NSAttributedString(string: window.title, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: ink.withAlphaComponent(window.isMinimized ? 0.6 : 0.92),
        ])
        title.alignmentMode = .center
        title.truncationMode = .end
        title.contentsScale = scale
        addSublayer(title)
    }

    /// Core Animation copies it for what is on the screen.
    override init(layer: Any) {
        window = (layer as? WindowCard)?.window ?? 0
        super.init(layer: layer)
    }

    /// What is in the window, instead of the drawing. Only call this without animations.
    func show(_ image: CGImage) {
        if opacity > 0 {
            let fade = CATransition()
            fade.duration = 0.18
            picture.add(fade, forKey: "fade")
        }
        picture.sublayers?.forEach { $0.isHidden = true }
        picture.contents = image
        picture.contentsGravity = .resizeAspectFill
        picture.minificationFilter = .trilinear
        picture.backgroundColor = nil
    }

    required init?(coder: NSCoder) { nil }
}
