import AppKit
import MagicPadCore

/// What the popup shows.
struct PopupState {
    enum Status: Equatable {
        case level(ControlKind)
        /// Something was just played or paused.
        case playback(PlaybackSymbol)
        case skip(Skip)
        /// Anything else that was done.
        case message(Readout)
    }

    var status = Status.level(.volume)
    var level = 0.0
    var song: Song?

    /// The song, if this has anything to do with it.
    var shownSong: Song? {
        switch status {
        case .level(.volume), .level(.position), .playback, .skip: return song
        default: return nil
        }
    }
}

/// Where the popup is, which also decides how it looks.
enum PopupDesign {
    /// Black. The notch opens into it.
    case notch
    /// Glass, in the top right corner of screens without a notch.
    case corner
}

/// Where everything is on the popup. x is measured from the middle of the notch, or from the right edge of the popup in
/// the corner, and y goes down from the top.
struct PopupLayout: Equatable {
    struct Symbol: Equatable {
        /// One of Apple's symbols, and how much of it is lit, like the waves of the speaker.
        var name: String
        var amount: Double
        var center: CGPoint
        var size: CGFloat

        init(_ look: (name: String, amount: Double), _ center: CGPoint, _ size: CGFloat) {
            (name, amount) = look
            self.center = center
            self.size = size
        }
    }

    struct Line: Equatable {
        var text: NSAttributedString
        var frame: CGRect
    }

    static let pillHeight: CGFloat = 48

    var body = CGRect.zero
    var radius: CGFloat = 0
    var cover: CGRect?
    /// Says which level it is, or what was done.
    var icon: Symbol?
    /// Next or previous song.
    var arrow: Symbol?
    /// Where the bar is, or was before it folded up.
    var bar: LevelBar.Place?
    var title: Line?
    var artist: Line?
    /// The level in percent.
    var value: Line?
    /// Whether the colors of the cover shine from below.
    var glows = false
}

// MARK: The designs

extension PopupDesign {
    func layout(_ state: PopupState, notch: CGSize) -> PopupLayout {
        switch self {
        case .corner: return pill(state)
        case .notch: return state.isShort ? note(state, notch) : player(state, notch)
        }
    }

    /// Everything in one row. It closes to the right.
    private func pill(_ state: PopupState) -> PopupLayout {
        let song = state.shownSong, room: CGFloat = song == nil ? 0 : 38
        let height = PopupLayout.pillHeight, full = 280 + room, middle = height / 2
        var layout = PopupLayout()
        var width = full
        var text: NSAttributedString?
        switch state.status {
        case .playback: width = song == nil ? 76 : 94
        case .skip: width = song == nil ? 76 : full
        case .message(let readout):
            let line = Self.text(readout.text, 13, .regular)
            width = line.width + 66
            text = line
        case .level: break
        }
        layout.body = CGRect(x: -width, y: 0, width: width, height: height)
        layout.radius = height / 2
        let left = layout.body.minX
        if song != nil { layout.cover = CGRect(x: left + 11, y: 8, width: 32, height: 32) }
        // The bar stays where it is while the glass closes around the symbol.
        let start = -full + room
        let symbol = CGPoint(x: song == nil ? -38 : -29, y: middle)
        let bar = LevelBar.Place(bar: CGRect(x: start + 55, y: middle - 3, width: 208, height: 6), symbol: symbol)
        switch state.status {
        case .level(let kind):
            layout.icon = .init(kind.symbol(level: state.level), CGPoint(x: start + 30, y: middle), 16)
            layout.bar = bar
        case .playback: layout.bar = bar
        case .skip(let skip):
            layout.arrow = .init(skip.symbol, symbol, 18)
            if let song {
                (layout.title, layout.artist) = Self.lines(
                    song, CGRect(x: left + 55, y: 0, width: width - 107, height: height), gap: 0)
            }
        case .message(let readout):
            layout.icon = .init((readout.symbol, 1), CGPoint(x: left + 29, y: middle), 13)
            if let text { layout.title = Self.line(text, x: left + 46, middle: middle, width: text.width + 2) }
        }
        return layout
    }

    /// The notch opens into a card with a large cover, whose colors shine from below.
    private func player(_ state: PopupState, _ notch: CGSize) -> PopupLayout {
        let height = notch.height, inset: CGFloat = 14
        var layout = PopupLayout()
        guard let song = state.shownSong else {
            // Another level has no cover.
            let half = notch.width / 2 + 42, middle = height + 15
            layout.body = CGRect(x: -half, y: 0, width: 2 * half, height: height + 36)
            layout.radius = 22
            if case .level(let kind) = state.status {
                layout.icon = .init(kind.symbol(level: state.level), CGPoint(x: -half + 29, y: middle), 16)
            }
            layout.bar = .init(bar: CGRect(x: -half + 50, y: middle - 3, width: 2 * half - 112, height: 6))
            layout.value = Self.percent(state.level, CGRect(x: half - 58, y: middle - 9, width: 40, height: 18))
            return layout
        }
        let side = height + 24, wing = side + 2 * inset, half = notch.width / 2 + wing
        let right = CGPoint(x: half - wing / 2, y: inset + side / 2)
        layout.radius = 28
        layout.glows = true
        layout.cover = CGRect(x: -half + inset, y: inset, width: side, height: side)
        (layout.title, layout.artist) = Self.lines(
            song, CGRect(x: -notch.width / 2 + 2, y: height + 3, width: notch.width + 16, height: inset + side - height - 3),
            gap: 1)
        layout.body = CGRect(x: -half, y: 0, width: 2 * half, height: side + 2 * inset)
        let bar = LevelBar.Place(
            bar: CGRect(x: -half + inset + 2, y: inset + side + 15, width: 2 * (half - inset - 2), height: 6),
            symbol: right, scale: 1.5)
        switch state.status {
        case .level(let kind):
            layout.bar = bar
            layout.icon = .init(kind.symbol(level: state.level), right, 21)
            layout.body.size.height += 26
        case .playback: layout.bar = bar
        case .skip(let skip): layout.arrow = .init(skip.symbol, right, 23)
        case .message: break
        }
        return layout
    }

    /// What needs only little room, below the notch: a message, or a symbol if macOS doesn't tell what is playing.
    private func note(_ state: PopupState, _ notch: CGSize) -> PopupLayout {
        let middle = notch.height + 17
        var layout = PopupLayout()
        var width = notch.width + 20
        layout.radius = 20
        switch state.status {
        case .message(let readout):
            let text = Self.text(readout.text, 13, .medium)
            width = max(width, text.width + 72)
            let left = -(text.width + 26) / 2
            layout.icon = .init((readout.symbol, 1), CGPoint(x: left + 9, y: middle), 14)
            layout.title = Self.line(text, x: left + 26, middle: middle, width: text.width + 2)
        case .skip(let skip): layout.arrow = .init(skip.symbol, CGPoint(x: 0, y: middle), 18)
        default:
            layout.bar = .init(
                bar: CGRect(x: -width / 2 + 18, y: middle - 3, width: width - 36, height: 6),
                symbol: CGPoint(x: 0, y: middle))
        }
        layout.body = CGRect(x: -width / 2, y: 0, width: width, height: notch.height + 36)
        return layout
    }

    // MARK: Text

    private static func text(
        _ text: String, _ size: CGFloat, _ weight: NSFont.Weight, _ strength: CGFloat = 1
    ) -> NSAttributedString {
        // Only the strength of the color counts. The popup decides whether it is white or black.
        NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: NSColor.white.withAlphaComponent(strength),
        ])
    }

    private static func line(
        _ text: NSAttributedString, x: CGFloat, middle: CGFloat, width: CGFloat, _ alignment: NSTextAlignment = .left
    ) -> PopupLayout.Line {
        let aligned = NSMutableAttributedString(attributedString: text)
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = .byTruncatingTail
        aligned.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: aligned.length))
        let height = text.size().height.rounded(.up)
        return .init(
            text: aligned,
            frame: CGRect(x: x.rounded(), y: (middle - height / 2).rounded(), width: width.rounded(.up), height: height))
    }

    /// The title above the artist, in the middle of the frame. Some videos have only a title.
    private static func lines(
        _ song: Song, _ frame: CGRect, gap: CGFloat
    ) -> (title: PopupLayout.Line?, artist: PopupLayout.Line?) {
        let title = song.title.isEmpty ? song.artist : song.title
        let artist = song.title.isEmpty ? "" : song.artist
        guard !title.isEmpty else { return (nil, nil) }
        let first = text(title, 13, .semibold)
        guard !artist.isEmpty else { return (line(first, x: frame.minX, middle: frame.midY, width: frame.width), nil) }
        let second = text(artist, 12, .regular, 0.65)
        let height = first.size().height + gap + second.size().height
        let top = frame.midY - height / 2
        return (
            line(first, x: frame.minX, middle: top + first.size().height / 2, width: frame.width),
            line(second, x: frame.minX, middle: top + height - second.size().height / 2, width: frame.width))
    }

    private static func percent(_ level: Double, _ frame: CGRect) -> PopupLayout.Line {
        let text = NSAttributedString(string: "\(Int((level * 100).rounded()))%", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.85),
        ])
        return line(text, x: frame.minX, middle: frame.midY, width: frame.width, .right)
    }
}

private extension PopupState {
    /// Whether there is so little to show that it fits below the notch.
    var isShort: Bool {
        switch status {
        case .message: return true
        case .playback, .skip: return song == nil
        case .level: return false
        }
    }
}

private extension Skip {
    var symbol: (name: String, amount: Double) { (self == .next ? "forward.fill" : "backward.fill", 1) }
}

private extension NSAttributedString {
    var width: CGFloat { size().width.rounded(.up) }
}
