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

/// Finds out which song or video is playing, and gets its cover.
///
/// This has a script of its own, apart from the one of `PlaybackState`: the first time, a cover takes tens of
/// milliseconds, and playing and scrubbing must never wait for that.
final class NowPlaying: @unchecked Sendable {
    static let shared = NowPlaying()

    /// Answers an s with the title, the artist, the album, what the cover is called and which app plays it, or with ? if
    /// nothing is playing. Answers a c with the number of bytes of the cover, and then the cover.
    private static let script = """
        ObjC.import('Foundation');
        $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework').load;
        ObjC.bindFunction('MRMediaRemoteGetNowPlayingInfo', ['void', ['id', 'id']]);
        const known = $.NSClassFromString('MRNowPlayingRequest');
        const input = $.NSFileHandle.fileHandleWithStandardInput;
        const output = $.NSFileHandle.fileHandleWithStandardOutput;
        const say = text => output.writeData($(text + '\\n').dataUsingEncoding($.NSUTF8StringEncoding));
        function song() {
            const info = known.localNowPlayingItem.nowPlayingInfo;
            const text = name => {
                const value = info.objectForKey('kMRMediaRemoteNowPlayingInfo' + name);
                return value.isNil() ? '' : ObjC.unwrap(value.description);
            };
            const app = known.localNowPlayingPlayerPath.client, parent = app.parentApplicationBundleIdentifier;
            return JSON.stringify([
                text('Title'), text('Artist'), text('Album'), text('ArtworkIdentifier'),
                ObjC.unwrap(parent.isNil() ? app.bundleIdentifier : parent) || '']);
        }
        let isWaiting = false;
        // What it gets is gone once this returns, and using it later would end the script.
        const receive = ObjC.block(['void', ['id']], info => {
            if (!isWaiting) return;
            isWaiting = false;
            let cover;
            try { cover = info.objectForKey('kMRMediaRemoteNowPlayingInfoArtworkData'); } catch (error) {}
            if (!cover || cover.isNil()) return say('0');
            say(String(cover.length));
            output.writeData(cover);
        });
        function sendCover() {
            isWaiting = true;
            $.MRMediaRemoteGetNowPlayingInfo($.NSOperationQueue.mainQueue.underlyingQueue, receive);
            const end = Date.now() + 1000;
            while (isWaiting && Date.now() < end) {
                $.NSRunLoop.currentRunLoop.runModeBeforeDate(
                    $.NSDefaultRunLoopMode, $.NSDate.dateWithTimeIntervalSinceNow(0.05));
            }
            if (isWaiting) {
                isWaiting = false;
                say('0');
            }
        }
        while (true) {
            const question = input.availableData;
            if (question.length == 0) break;
            const text = ObjC.unwrap($.NSString.alloc.initWithDataEncoding(question, $.NSUTF8StringEncoding));
            if (text[0] == 'c') {
                sendCover();
            } else {
                let answer = '?';
                try { answer = song(); } catch (error) {}
                say(answer);
            }
        }
        """

    private let queue = DispatchQueue(label: "MagicPad.song", qos: .userInitiated)

    // All only used on the queue.
    private var helper: HelperScript?
    /// Whether it ever gave an answer. If not, trying again is no use.
    private var works = false
    private var latest: Song?
    /// What the script said about the latest song.
    private var facts: [String] = []
    /// Some apps say what they play before they have its cover.
    private var tries = 0

    /// Gets everything ready ahead of time.
    func start() {
        queue.async { [self] in
            helper = HelperScript(Self.script)
            works = helper?.ask("s", timeout: 5000) != nil
            if works { read() } else { stop() }
        }
    }

    /// Calls back on the main thread with what is playing, or nil if there is nothing or macOS doesn't tell. This takes a
    /// few milliseconds, and longer if there is a new cover.
    func look(_ completion: @escaping @MainActor (Song?) -> Void) {
        queue.async { [self] in
            if helper == nil, works { helper = HelperScript(Self.script) }
            read()
            let song = latest
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(song) } }
        }
    }

    private func read() {
        guard let helper else { return latest = nil }
        guard let answer = helper.ask("s", timeout: 1000) else { return stop() }
        guard let new = try? JSONDecoder().decode([String].self, from: Data(answer.utf8)), new.count == 5,
              !new[0].isEmpty || !new[1].isEmpty || !new[3].isEmpty
        else {
            facts = []
            latest = nil
            return
        }
        let isNew = new != facts
        if isNew {
            facts = new
            tries = 6
        }
        guard isNew || tries > 0 else { return }
        tries -= 1
        guard let data = helper.askForData("c", timeout: 2000) else { return stop() }
        let id = new.joined(separator: "\n")
        if let cover = Self.picture(from: data) {
            tries = 0
            latest = Song(id: id + "\ncover", title: new[0], artist: new[1], cover: cover, glow: Self.glow(of: cover))
        } else if isNew {
            let icon = Self.icon(of: new[4])
            latest = Song(id: id, title: new[0], artist: new[1], cover: icon, glow: icon.flatMap(Self.glow))
        }
    }

    private func stop() {
        helper?.stop()
        helper = nil
        facts = []
        latest = nil
    }

    // MARK: Pictures

    /// Square and no larger than needed, so that drawing it takes no time.
    private static func picture(from data: Data) -> CGImage? {
        guard !data.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 480,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let side = min(image.width, image.height)
        return image.cropping(to: CGRect(
            x: (image.width - side) / 2, y: (image.height - side) / 2, width: side, height: side))
    }

    private static func icon(of app: String) -> CGImage? {
        guard let place = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) else { return nil }
        var frame = CGRect(x: 0, y: 0, width: 256, height: 256)
        guard let image = NSWorkspace.shared.icon(forFile: place.path)
            .cgImage(forProposedRect: &frame, context: nil, hints: nil) else { return nil }
        // Without the empty space around it.
        let edge = CGFloat(image.width) * 0.1
        return image.cropping(to: CGRect(x: 0, y: 0, width: image.width, height: image.height).insetBy(dx: edge, dy: edge))
    }

    /// Mixes the colors from all over the picture, until no shapes are left.
    private static func glow(of image: CGImage) -> CGImage? {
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
