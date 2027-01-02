import AppKit
import SwiftUI

/// A Mac without a screen, whose clock only moves from one frame to the next. Windows are only layers here, in front of a picture of
/// a desktop, and a `Recorder` makes a video of them.
///
/// The views don't notice. They get the time, timers, delays, display links, animations, the pointer and clicks as always.
@MainActor
final class Sim {
    static private(set) var shared: Sim!

    /// The part of the screen in the video, in points from the top left corner.
    var region = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    /// Pixels for each point, like 2 on a Retina screen.
    var scale = 1.0
    /// Of the video. Stills are always in full size.
    var videoHeight = Double(simSettings["HEIGHT"] ?? "") ?? 720
    /// Pictures a second. Fewer are done sooner, for a quick look.
    let fps = Double(simSettings["FPS"] ?? "") ?? 60
    /// In seconds, as seen in the video. Nil if `finish()` ends it.
    var length: Double?
    /// How many times slower everything is. Can change at any time.
    var slow = Double(simSettings["SLOW"] ?? "") ?? 1
    /// Whether the pointer can be seen.
    var showsPointer = false
    /// The desktop. Another picture, or nil for `background`.
    var wallpaper: CGImage?
    var background = NSColor.black

    static let screen = CGSize(width: 1920, height: 1080)
    let output: URL
    private(set) var isDark = true
    private var recorder: Recorder!
    private let start: UInt64
    private var began: UInt64 = 0
    private var isDone = false
    private var plans: [(time: Double, action: @MainActor () -> Void)] = []
    private var everyFrame: [@MainActor (Double) -> Void] = []
    private var stills: [URL] = []
    /// Everything is in here, in points and counted from the bottom left, like a Mac's screen.
    let stage = CALayer()
    private let desktop = CALayer()
    private let arrow = CALayer()

    /// Seconds since the start, as the views see it. In slow motion, this is less than what is seen in the video.
    private(set) var time = 0.0
    /// Seconds of the video so far.
    private(set) var filmed = 0.0
    /// How long the next frame is, if not always the same.
    var nextStep: (() -> Double)?

    init(to output: URL) {
        self.output = output
        simStart()
        start = simNow()
        Self.shared = self
        FakeWindows.install()
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        setLook(isDark: simSettings["LOOK"] != "light")
    }

    // MARK: For scenes

    func setLook(isDark: Bool) {
        self.isDark = isDark
        NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        if simSettings["DESKTOP"] != "none", let image = NSImage(contentsOfFile: Self.desktopFile(isDark: isDark)) {
            wallpaper = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        simAtOnce { desktop.contents = wallpaper }
    }
    static func setLook(isDark: Bool) { shared.setLook(isDark: isDark) }
    /// Next to the program.
    private static func desktopFile(isDark: Bool) -> String {
        URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            .appendingPathComponent("desktop-\(isDark ? "dark" : "light").png").path
    }

    /// Shows a view on the screen, in a see-through window. `frame` is counted from the top left. Without one, it fills the region.
    @discardableResult
    func show(_ view: NSView, in frame: CGRect? = nil) -> NSWindow {
        let frame = frame ?? region
        let place = CGRect(x: frame.minX, y: Self.screen.height - frame.maxY, width: frame.width, height: frame.height)
        let window = ActivePanel(contentRect: place, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.contentView = view
        window.orderFrontRegardless()
        return window
    }
    @discardableResult
    func show(_ view: some View, in frame: CGRect? = nil) -> NSWindow { show(NSHostingView(rootView: view), in: frame) }

    /// Does something at a time, in seconds since the start.
    func at(_ time: Double, _ action: @escaping @MainActor () -> Void) { plans.append((time, action)) }
    func after(_ delay: Double, _ action: @escaping @MainActor () -> Void) { at(time + delay, action) }
    /// Called before every frame, with the seconds since the start.
    func eachFrame(_ action: @escaping @MainActor (Double) -> Void) { everyFrame.append(action) }
    /// Saves the next frame as a picture in full size.
    func still(_ name: String) { stills.append(output.deletingPathExtension().appendingPathExtension("\(name).png")) }
    func finish() { isDone = true }
    /// How much time has passed for the app and for real, and for what.
    var report: String { String(format: "%.1f s in %.1f s: ", filmed, Double(simReal() - began) / 1e9) + recorder.report + ", \(recorder.count) frames" }
    /// Gives the pixels of a part of the next frame to `use`, counted from the top left.
    func photograph(_ part: CGRect, _ use: @escaping ([UInt8]) -> Void) { recorder.photograph(part, use) }

    /// The camera is in front of everything. The app has to be told about it too, see `NotchBody.swift`.
    func drawNotch(_ size: CGSize) {
        let cutout = CALayer()
        cutout.frame = CGRect(x: (Self.screen.width - size.width) / 2, y: Self.screen.height - size.height, width: size.width, height: size.height)
        cutout.backgroundColor = .black
        cutout.cornerRadius = 9
        cutout.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        cutout.zPosition = 8_000
        stage.addSublayer(cutout)
    }

    // MARK: Pointer and keys

    /// From the top left of the screen.
    var pointer = CGPoint(x: 1250, y: 430) {
        didSet { if pointer != oldValue { FakeWindows.movePointer(to: pointer, isDown: isButtonDown) } }
    }
    private(set) var isButtonDown = false
    func press() {
        isButtonDown = true
        FakeWindows.button(.leftMouseDown, at: pointer)
    }
    func release() {
        isButtonDown = false
        FakeWindows.button(.leftMouseUp, at: pointer)
    }
    func key(_ code: UInt16, _ characters: String = "") { FakeWindows.key(code, characters) }

    // MARK: Running

    func run() throws {
        began = simReal()
        recorder = try Recorder(
            size: CGSize(width: region.width * scale, height: region.height * scale), videoHeight: videoHeight, fps: Int32(fps), to: output)
        stage.anchorPoint = .zero
        stage.bounds.size = Self.screen
        stage.transform = CATransform3DTranslate(
            CATransform3DMakeScale(scale, scale, 1), -region.minX, region.maxY - Self.screen.height, 0)
        desktop.frame = stage.bounds
        desktop.backgroundColor = background.cgColor
        desktop.contents = wallpaper
        desktop.contentsGravity = .resizeAspectFill
        desktop.masksToBounds = true
        desktop.zPosition = -1
        arrow.anchorPoint = CGPoint(x: 0, y: 1)
        arrow.zPosition = 10_000
        stage.addSublayer(desktop)
        stage.addSublayer(arrow)
        recorder.root.addSublayer(stage)

        // The first frame takes longest, so it isn't part of the time.
        let ready = simReal()
        while !isDone, length.map({ filmed < $0 - 1e-6 }) ?? true, filmed < 300 { frame() }
        recorder.finish()
        let end = simReal(), took = Double(end - ready) / 1e9
        Swift.print(String(
            format: "%@: %.1f s of video in %.1f s, %.1f times as fast as playing it (%.1f s with starting). %d frames, %d of them different, %.0f per second. %@",
            output.lastPathComponent, filmed, took, filmed / took, Double(end - began) / 1e9, recorder.count, recorder.different,
            Double(recorder.count) / took, simSettings["TIMES"] == nil ? "" : recorder.report + ", \(started) timers"))
    }

    private func frame() {
        let now = start + UInt64((time * 1e9).rounded())
        if Recorder.isOff { simJump(now) }
        recorder.measure("timers") { while simNext(now) != 0 {
                started += 1
                if simSettings["TRACE"] != nil { Swift.print(String(format: "timer in frame %d, at %.4f", recorder.count, Double(simNow() - start) / 1e9)) }
                FakeWindows.runLoop()
            } }
        recorder.measure("events") {
            while let index = plans.indices.filter({ plans[$0].time <= time + 1e-6 }).min(by: { plans[$0].time < plans[$1].time }) {
                plans.remove(at: index).action()
            }
            everyFrame.forEach { $0(time) }
            runMainQueue(nil)
        }
        recorder.measure("links") { FakeLink.tickAll() }
        // SwiftUI and AppKit draw what has changed in here.
        recorder.measure("views") { FakeWindows.runLoop() }
        simAtOnce {
            FakeWindows.arrange(in: stage)
            arrow.isHidden = !showsPointer || FakeWindows.isPointerHidden
            let shape = FakeWindows.cursor
            if arrow.contents == nil || shape !== shownCursor {
                shownCursor = shape
                arrow.contents = shape.image.cgImage(forProposedRect: nil, context: nil, hints: nil)
                arrow.bounds.size = shape.image.size
            }
            arrow.position = CGPoint(x: pointer.x - shape.hotSpot.x, y: Self.screen.height - pointer.y + shape.hotSpot.y)
        }
        // A moment later: what starts in this frame has to have started. At exactly that time, rounding decides whether it has, and
        // before it, Core Animation draws some layers without their animation. That was a flash in one frame.
        recorder.add(at: Double(now) / 1e9 + 2e-5, stills: stills)
        stills = []
        let step = nextStep?() ?? 1 / fps
        filmed += step
        time += step / slow
    }
    private var shownCursor: NSCursor?
    private var started = 0
}

func simAtOnce(_ change: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    change()
    CATransaction.commit()
}

/// macOS only draws clear glass in the active window.
private final class ActivePanel: NSPanel {
    @objc(hasKeyAppearance) var looksActive: Bool { true }
}

@_silgen_name("_dispatch_main_queue_callback_4CF") private func runMainQueue(_ message: UnsafeMutableRawPointer?)
