/// The way a finger moves on a control.
public enum PadAxis: Equatable, Sendable {
    /// From left to right.
    case across
    /// From bottom to top.
    case upright

    /// Trackpads are about 1.6 times as wide as they are high.
    static let proportion = 1.6

    public var other: PadAxis { self == .across ? .upright : .across }

    /// Where a finger is along this axis. In both directions, 1 is as far as the trackpad is wide, so
    /// that the same movement counts for the same.
    func position(of touch: Touch) -> Double { self == .across ? touch.x : touch.y / Self.proportion }

    func length(of area: PadArea) -> Double {
        self == .across ? area.right - area.left : (area.top - area.bottom) / Self.proportion
    }

    /// Where the full range of an area fits. A finger's center cannot reach the trackpad's physical
    /// edges, so the range stops a little short of them.
    func usable(of area: PadArea) -> ClosedRange<Double> {
        self == .across
            ? max(area.left, 0.05)...min(area.right, 0.95)
            : max(area.bottom / Self.proportion, 0.05)...min(area.top / Self.proportion, 1 / Self.proportion - 0.05)
    }
}

/// What a control does. The raw values are saved, so they have to stay the same.
public enum ControlKind: String, CaseIterable, Sendable {
    // Slides
    case volume, brightness, keyboardLight, microphone, nightShift, position
    // Swipes and choices
    case songs, apps, soundOutput
    // Lists
    case queue
    // Buttons
    case playPause, mute, muteMicrophone, darkMode, keepAwake, lockScreen, displayOff, missionControl,
        showDesktop, screenshot

    /// How it is used.
    public var gesture: GestureKind {
        switch self {
        case .volume, .brightness, .keyboardLight, .microphone, .nightShift, .position: return .slide
        case .songs, .soundOutput: return .swipe
        case .apps: return .choose
        case .queue: return .list
        default: return .press
        }
    }

    /// Whether a tap or a press does something, also on a slider.
    public var canPress: Bool {
        switch self {
        case .brightness, .keyboardLight: return false
        default: return gesture == .slide || gesture == .press
        }
    }

    /// The way a finger always moves on it, whatever its shape. A list goes up and down on the screen too.
    var fixedAxis: PadAxis? { gesture == .list ? .upright : nil }

    /// Whether it can be used up and down as well as left and right.
    public var canTurn: Bool { gesture != .press && fixedAxis == nil }

    /// As in the menus of a Mac.
    public var title: String {
        switch self {
        case .volume: return "Volume"
        case .brightness: return "Brightness"
        case .keyboardLight: return "Keyboard Light"
        case .microphone: return "Microphone"
        case .nightShift: return "Night Shift"
        case .position: return "Scrubber"
        case .songs: return "Songs"
        case .apps: return "Switch Apps"
        case .queue: return "Queue"
        case .soundOutput: return "Sound Output"
        case .playPause: return "Play or Pause"
        case .mute: return "Mute Sound"
        case .muteMicrophone: return "Mute Mic"
        case .darkMode: return "Dark Mode"
        case .keepAwake: return "Keep Awake"
        case .lockScreen: return "Lock Screen"
        case .displayOff: return "Display Off"
        case .missionControl: return "Mission Control"
        case .showDesktop: return "Show Desktop"
        case .screenshot: return "Screenshot"
        }
    }

    /// What using it does, in one sentence.
    public func hint(_ axis: PadAxis) -> String {
        let more = axis == .across ? "Right" : "Up", less = axis == .across ? "left" : "down"
        switch self {
        case .volume: return "\(more) is louder. Press once to play or pause."
        case .brightness: return "\(more) is brighter, \(less) is darker."
        case .keyboardLight: return "\(more) is brighter, \(less) is darker."
        case .microphone: return "\(more) is louder. Press once to mute."
        case .nightShift: return "\(more) is warmer. Press once to turn it on or off."
        case .position: return "\(more) is later in the song or video. Press once to play or pause."
        case .songs: return "\(more) for the next song, \(less) for the previous one."
        case .apps: return "\(more) goes to the app you used last, \(less) to the oldest one."
        case .queue: return "Goes through the songs that Spotify plays next. Let go of the key to play one."
        case .soundOutput: return "\(more) for the next speakers or headphones, \(less) for the previous ones."
        case .playPause: return "Plays or pauses whatever is playing."
        case .mute: return "Turns the sound off or back on."
        case .muteMicrophone: return "Turns the microphone off or back on."
        case .darkMode: return "Changes between dark and light."
        case .keepAwake: return "Keeps the Mac and its display on until you press again."
        case .lockScreen: return "Locks the Mac right away."
        case .displayOff: return "Turns the display off right away."
        case .missionControl: return "Shows all open windows."
        case .showDesktop: return "Moves all windows aside, or back."
        case .screenshot: return "Opens the tools for screenshots and recordings."
        }
    }

    /// How large it is when it is new.
    var standardSize: PadArea.Size {
        switch gesture {
        case .slide, .choose: return PadArea.Size(width: 0.5, height: 0.2)
        case .swipe: return PadArea.Size(width: 0.4, height: 0.22)
        case .list: return PadArea.Size(width: 0.26, height: 0.44)
        case .press: return PadArea.Size(width: 0.17, height: 0.24)
        }
    }

    var minSize: PadArea.Size {
        gesture == .press ? PadArea.Size(width: 0.12, height: 0.12) : .minForSlides
    }
}

/// A control on the trackpad: what it does and where.
public struct Control: Equatable, Sendable {
    public let kind: ControlKind
    public var area: PadArea

    public init(_ kind: ControlKind, area: PadArea) {
        self.kind = kind
        self.area = kind.fixedAxis.map(area.facing) ?? area
    }

    /// A new one with its center at this point, which can also be outside the trackpad.
    public init(_ kind: ControlKind, x: Double, y: Double) {
        self.init(kind, area: PadArea(x: x, y: y, size: kind.standardSize))
    }

    /// What is on the trackpad until the user changes it. The last one is on top.
    public static let standard = [
        Control(.songs, area: .standardSongs), Control(.volume, area: .standardVolume),
    ]

    public var axis: PadAxis { area.axis }

    var minSize: PadArea.Size {
        kind.gesture != .press && area.turnedTo == .upright ? .minUpright : kind.minSize
    }

    public func dragged(_ edges: PadArea.Edges, x: Double, y: Double, around others: [PadArea] = []) -> Control {
        Control(kind, area: area.dragged(edges, x: x, y: y, around: others, atLeast: minSize))
    }

    /// In the nearest place that is free. If there is no room for it, it gets smaller. Nil if it doesn't
    /// even fit in its smallest size.
    public func placed(around others: [PadArea]) -> Control? {
        area.fitted(around: others, atLeast: minSize).map { Control(kind, area: $0) }
    }

    /// The same one, used up and down instead of left and right, or the other way around. It stays where it is, unless
    /// it is too low for that and has to grow. Nil if there is no room to.
    public func turned(around others: [PadArea]) -> Control? {
        guard kind.canTurn else { return nil }
        let turned = Control(kind, area: area.turned), size = area.size, min = turned.minSize
        if size.width >= min.width - 1e-9, size.height >= min.height - 1e-9 { return turned }
        let larger = PadArea.Size(width: max(size.width, min.width), height: max(size.height, min.height))
        return Control(kind, area: turned.area.resized(to: larger)).placed(around: others)
    }

    // MARK: Saving

    public static func save(_ controls: [Control]) -> [String: [Double]] {
        Dictionary(controls.map { ($0.kind.rawValue, $0.area.saved) }, uniquingKeysWith: { $1 })
    }

    /// Leaves out what this version doesn't know.
    public static func load(_ saved: [String: [Double]]) -> [Control] {
        ControlKind.allCases.reversed().compactMap { kind in
            saved[kind.rawValue].flatMap(PadArea.init(saved:)).map { Control(kind, area: $0) }
        }
    }

    /// What versions with only a volume area and a song area saved.
    public static func load(volumeArea: [Double]?, songArea: [Double]?) -> [Control] {
        let volume = volumeArea.flatMap(PadArea.init(saved:)) ?? .standardVolume
        // The volume area may have been moved to where the song area normally is, before there was one.
        let songs = songArea.flatMap(PadArea.init(saved:)).map { Control(.songs, area: $0) }
            ?? Control(.songs, area: .standardSongs).placed(around: [volume])
        return [songs, Control(.volume, area: volume)].compactMap { $0 }
    }
}
