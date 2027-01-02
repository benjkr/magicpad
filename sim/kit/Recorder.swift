import AVFoundation
import AppKit
import Metal
import QuartzCore
import SwiftUI
import VideoToolbox

@_silgen_name("sim_start") func simStart()
@_silgen_name("sim_now") func simNow() -> UInt64
@_silgen_name("sim_next") func simNext(_ until: UInt64) -> Int32
@_silgen_name("sim_jump") func simJump(_ to: UInt64)
@_silgen_name("sim_real") func simReal() -> UInt64

let simSettings = ProcessInfo.processInfo.environment

/// Draws layers as they are at any moment, without a screen, and makes a video of them. Core Animation's own renderer does
/// the drawing, on the graphics card, so blur and Liquid Glass look like they do on the screen.
final class Recorder {
    /// A buffer for the video that is also a texture. There are only a few, which are used again and again.
    private final class Picture {
        let buffer: CVPixelBuffer, texture: MTLTexture
        /// Who still needs it: the encoder, and the next picture, which is compared with it.
        var uses = 0
        init(_ buffer: CVPixelBuffer, _ texture: MTLTexture) { (self.buffer, self.texture) = (buffer, texture) }
    }

    /// Nothing is drawn and there is no video, except when somebody asks for a picture. Animations go on all the same.
    static let isOff = simSettings["CHECK"] != nil

    let root = CALayer()
    /// Of the video. The layers are drawn in full size.
    private let width: Int, height: Int, fps: Int32
    private let fullWidth: Int, fullHeight: Int
    private let device = MTLCreateSystemDefaultDevice()!
    private let queue: MTLCommandQueue
    private let target: MTLTexture
    private let renderer: CARenderer
    private let flip: MTLRenderPipelineState
    private let movie: Movie!
    /// Also a hard limit, so that a mistake can't fill the memory of a Mac that others use too.
    private static let pictures = 40
    private let available = DispatchSemaphore(value: pictures)
    private let lock = NSLock()
    private var free: [Picture] = []
    /// Only used on `checking`.
    private var previous: Picture?
    private let checking = DispatchQueue(label: "checking")
    private(set) var count = 0
    /// How many of them were different from the one before.
    private(set) var different = 0

    /// `size` is what is drawn, in pixels. The video can be less high, stills are always in full size.
    init(size: CGSize, videoHeight: Double, fps: Int32 = 60, to url: URL) throws {
        fullWidth = Int(size.width.rounded())
        fullHeight = Int(size.height.rounded())
        let share = min(1, videoHeight / size.height)
        width = Int((size.width * share / 2).rounded()) * 2
        height = Int((size.height * share / 2).rounded()) * 2
        self.fps = fps
        queue = device.makeCommandQueue()!
        let wanted = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: fullWidth, height: fullHeight, mipmapped: false)
        wanted.usage = [.renderTarget, .shaderRead]
        wanted.storageMode = .private
        target = device.makeTexture(descriptor: wanted)!
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        renderer = CARenderer(mtlTexture: target, options: [kCARendererMetalCommandQueue: queue, kCARendererColorSpace: sRGB])
        root.frame = CGRect(x: 0, y: 0, width: fullWidth, height: fullHeight)
        root.masksToBounds = true
        root.backgroundColor = .black
        renderer.layer = root
        renderer.bounds = root.bounds
        // Core Animation counts from the bottom, a video from the top.
        let library = try device.makeLibrary(source: """
            #include <metal_stdlib>
            using namespace metal;
            struct V { float4 place [[position]]; float2 spot; };
            vertex V corner(uint i [[vertex_id]]) {
                float2 p = float2(i == 1 ? 3 : -1, i == 2 ? 3 : -1);
                return { float4(p, 0, 1), p * 0.5 + 0.5 };
            }
            fragment float4 flip(V v [[stage_in]], texture2d<float> image [[texture(0)]]) {
                constexpr sampler smooth(filter::linear, address::clamp_to_edge);
                // A pixel of the video is up to a few of the picture: the average of 16 points in it.
                float2 size = fwidth(v.spot);
                if (size.x * image.get_width() < 1.01) return float4(image.sample(smooth, v.spot).rgb, 1);
                float3 sum = 0;
                for (int x = 0; x < 4; x++) for (int y = 0; y < 4; y++)
                    sum += image.sample(smooth, v.spot + size * (float2(x, y) - 1.5) / 4).rgb;
                return float4(sum / 16, 1);
            }
            """, options: nil)
        let pass = MTLRenderPipelineDescriptor()
        pass.vertexFunction = library.makeFunction(name: "corner")
        pass.fragmentFunction = library.makeFunction(name: "flip")
        pass.colorAttachments[0].pixelFormat = .bgra8Unorm
        flip = try device.makeRenderPipelineState(descriptor: pass)
        movie = Self.isOff ? nil : try Movie(width: width, height: height, fps: fps, url: url)
        for _ in Self.isOff ? 0..<0 : 0..<Self.pictures { free.append(makePicture(width, height)) }
        if simSettings["TIMES"] != nil { countPasses() }
    }

    /// Counts what Core Animation has the graphics processor do: how often it draws into a picture, and how many pixels these have. Every
    /// blur, mask and piece of glass takes some of their own. Unlike the time it takes, this is the same each time and on every Mac.
    private func countPasses() {
        let name = NSSelectorFromString("renderCommandEncoderWithDescriptor:")
        guard let sample = queue.makeCommandBuffer(), let method = class_getInstanceMethod(object_getClass(sample), name) else { return }
        typealias Make = @convention(c) (AnyObject, Selector, MTLRenderPassDescriptor) -> AnyObject?
        let make = unsafeBitCast(method_getImplementation(method), to: Make.self)
        let counting: @convention(block) (AnyObject, MTLRenderPassDescriptor) -> AnyObject? = { [self] buffer, pass in
            if isDrawing, let texture = pass.colorAttachments[0].texture {
                let width = pass.renderTargetWidth > 0 ? pass.renderTargetWidth : texture.width, height = pass.renderTargetHeight > 0 ? pass.renderTargetHeight : texture.height
                passes += 1
                // The picture itself isn't drawn as a whole, only what has changed.
                if texture === target { return make(buffer, name, pass) }
                pixels += width * height
                if simSettings["PASSES"] != nil { lock.withLock { sizes[width << 16 | height, default: 0] += 1 } }
            }
            return make(buffer, name, pass)
        }
        method_setImplementation(method, imp_implementationWithBlock(counting))
    }
    private var isDrawing = false, passes = 0, pixels = 0, sizes: [Int: Int] = [:]

    private func makePicture(_ width: Int, _ height: Int) -> Picture {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, [
            kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]] as CFDictionary, &buffer)
        CVBufferSetAttachment(buffer!, kCVImageBufferCGColorSpaceKey, CGColorSpace(name: CGColorSpace.sRGB)!, .shouldPropagate)
        let wanted = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        wanted.usage = .renderTarget
        return Picture(buffer!, device.makeTexture(descriptor: wanted, iosurface: CVPixelBufferGetIOSurface(buffer!)!.takeUnretainedValue(), plane: 0)!)
    }

    private func release(_ picture: Picture) {
        let isFree = lock.withLock {
            picture.uses -= 1
            if picture.uses == 0 { free.append(picture) }
            return picture.uses == 0
        }
        if isFree { available.signal() }
    }

    /// Draws beside the main thread, which is already busy with the next frame. Only what changes the layers has to wait: see `add`.
    private let drawing = DispatchQueue(label: "drawing", qos: .userInteractive)

    /// Before the next changes reach the layers, the last frame has to be drawn. Core Animation tells right before that.
    private func holdChanges() {
        let hook = NSSelectorFromString("addCommitHandler:forPhase:")
        guard CATransaction.responds(to: hook), simSettings["SERIAL"] == nil else { return drawing.sync {} }
        typealias Hook = @convention(c) (AnyClass, Selector, @escaping @convention(block) () -> Void, Int32) -> Void
        let add = unsafeBitCast(CATransaction.method(for: hook), to: Hook.self)
        // Before the commit.
        add(CATransaction.self, hook, { [self] in measure("hold") { drawing.sync {} } }, 1)
    }

    private var wanted: (part: CGRect, use: ([UInt8]) -> Void)?
    func photograph(_ part: CGRect, _ use: @escaping ([UInt8]) -> Void) { wanted = (part, use) }

    /// For checks: animations go on, but nothing is drawn unless somebody wants a picture, and then only that part.
    private func tick(at time: Double) {
        count += 1
        if wanted != nil { Unpainted.paint() }
        CATransaction.flush()
        renderer.beginFrame(atTime: time, timeStamp: nil)
        if let part = wanted?.part {
            renderer.addUpdate(CGRect(x: part.minX, y: Double(fullHeight) - part.maxY, width: part.width, height: part.height))
        }
        _ = renderer.updateBounds()
        if wanted != nil { renderer.render() }
        renderer.endFrame()
        guard let (part, use) = wanted else { return }
        wanted = nil
        let picture = makePicture(fullWidth, fullHeight), commands = queue.makeCommandBuffer()!
        copy(to: picture, with: commands)
        commands.commit()
        commands.waitUntilCompleted()
        CVPixelBufferLockBaseAddress(picture.buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(picture.buffer, .readOnly) }
        let base = CVPixelBufferGetBaseAddress(picture.buffer)!, row = CVPixelBufferGetBytesPerRow(picture.buffer)
        use((Int(part.minY)..<Int(part.maxY)).flatMap { y in
            UnsafeRawBufferPointer(start: base + y * row + Int(part.minX) * 4, count: Int(part.width) * 4)
        })
    }

    private func copy(to picture: Picture, with commands: MTLCommandBuffer) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = picture.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        let encoder = commands.makeRenderCommandEncoder(descriptor: pass)!
        encoder.setRenderPipelineState(flip)
        encoder.setFragmentTexture(target, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    /// Adds the next frame: what the layers look like at this moment. With files, it is also saved as pictures.
    func add(at time: Double, stills: [URL] = []) {
        if Self.isOff { return tick(at: time) }
        measure("wait") { available.wait() }
        let picture = lock.withLock { free.removeLast() }
        picture.uses = 2
        let index = count
        count += 1
        // What has changed until now belongs to this frame.
        CATransaction.flush()
        drawing.async { [self] in
            autoreleasepool {
                let start = simReal()
                defer { drawingTime += Double(simReal() - start) / 1e9 }
                renderer.beginFrame(atTime: time, timeStamp: nil)
                // Core Animation knows what has changed, and only that is drawn. The rest is still there from the last frame.
                if index == 0 || simSettings["FULL"] != nil { renderer.addUpdate(renderer.bounds) }
                let changed = renderer.updateBounds()
                if !changed.isEmpty, !changed.isNull {
                    drawn += 1
                    area += changed.width * changed.height / (renderer.bounds.width * renderer.bounds.height)
                    isDrawing = true
                    renderer.render()
                }
                renderer.endFrame()
                isDrawing = false
                let full = stills.isEmpty ? nil : makePicture(fullWidth, fullHeight)
                let commands = queue.makeCommandBuffer()!
                for picture in [picture, full].compactMap({ $0 }) { copy(to: picture, with: commands) }
                commands.commit()
                checking.async { [self] in
                    commands.waitUntilCompleted()
                    if let full { stills.forEach { save(full.buffer, to: $0) } }
                    // The same picture again only makes the one before last longer.
                    let isSame = previous.map { isEqual($0.buffer, picture.buffer) } ?? false
                    previous.map(release)
                    previous = picture
                    guard !isSame else { return release(picture) }
                    different += 1
                    movie.add(picture.buffer, at: index) { [self] in release(picture) }
                }
            }
        }
        holdChanges()
    }
    private var drawingTime = 0.0, drawn = 0, area = 0.0

    private func isEqual(_ a: CVPixelBuffer, _ b: CVPixelBuffer) -> Bool {
        for buffer in [a, b] { CVPixelBufferLockBaseAddress(buffer, .readOnly) }
        defer { for buffer in [a, b] { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) } }
        guard let first = CVPixelBufferGetBaseAddress(a), let second = CVPixelBufferGetBaseAddress(b) else { return false }
        let row = CVPixelBufferGetBytesPerRow(a)
        return (0..<height).allSatisfy { memcmp(first + $0 * row, second + $0 * row, width * 4) == 0 }
    }

    private func save(_ buffer: CVPixelBuffer, to url: URL) {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let picture = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: fullWidth, height: fullHeight, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage()
        guard let picture, let data = NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:]) else { return }
        try? data.write(to: url)
    }

    func finish() {
        measure("rest") {
            drawing.sync {}
            checking.sync {}
            movie.finish(length: count)
        }
        spent["(drawing)"] = drawingTime
    }

    // MARK: Where the time goes

    private(set) var spent: [String: Double] = [:]

    func measure<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
        let start = simReal()
        defer { spent[name, default: 0] += Double(simReal() - start) / 1e9 }
        return try work()
    }

    var report: String {
        spent.sorted { $0.value > $1.value }.filter { $0.value > 0.02 }.map { String(format: "%@ %.2f", $0.key, $0.value) }.joined(separator: ", ")
            + String(
                format: ", %d drawn, %.0f%% of each, %.1f passes with %.2f million pixels for each", drawn, area / Double(max(drawn, 1)) * 100,
                Double(passes) / Double(max(drawn, 1)), Double(pixels) / Double(max(drawn, 1)) / 1e6)
            + sizes.sorted { $0.value * ($0.key >> 16) * ($0.key & 0xffff) > $1.value * ($1.key >> 16) * ($1.key & 0xffff) }.prefix(40).map { "\n  \($0.value)x \($0.key >> 16)x\($0.key & 0xffff)" }.joined()
    }
}

/// Encodes with several encoders at once. A single one is slower than the drawing. Each gets a piece of the video in turn, which
/// starts with a complete picture, so that they fit together.
private final class Movie {
    private static let piece = 12
    private let fps: Int32
    private let writer: AVAssetWriter
    private var input: AVAssetWriterInput?
    private var encoders: [(session: VTCompressionSession, queue: DispatchQueue)] = []
    private var added = 0
    private let writing = DispatchQueue(label: "writing")
    /// What is encoded, but not yet in the video, because an earlier one is still missing. Only used on `writing`, like the next one.
    private var done: [Int: CMSampleBuffer] = [:]
    private var written = 0

    init(width: Int, height: Int, fps: Int32, url: URL) throws {
        self.fps = fps
        try? FileManager.default.removeItem(at: url)
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        for index in 0..<(simSettings["ENCODERS"].flatMap { Int($0) } ?? 3) {
            var made: VTCompressionSession?
            let status = VTCompressionSessionCreate(
                allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_H264, encoderSpecification: nil,
                imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &made)
            guard let session = made else { throw NSError(domain: "encoder", code: Int(status)) }
            for (key, value) in [
                kVTCompressionPropertyKey_AllowFrameReordering: false, kVTCompressionPropertyKey_RealTime: false,
                kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_H264_High_AutoLevel,
                kVTCompressionPropertyKey_ExpectedFrameRate: fps, kVTCompressionPropertyKey_AverageBitRate: max(6_000_000, width * height * 12),
                kVTCompressionPropertyKey_ColorPrimaries: kCVImageBufferColorPrimaries_ITU_R_709_2,
                kVTCompressionPropertyKey_TransferFunction: kCVImageBufferTransferFunction_ITU_R_709_2,
                kVTCompressionPropertyKey_YCbCrMatrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2,
            ] as [CFString: Any] { VTSessionSetProperty(session, key: key, value: value as CFTypeRef) }
            VTCompressionSessionPrepareToEncodeFrames(session)
            encoders.append((session, DispatchQueue(label: "encoder \(index)")))
        }
    }

    /// `isFree` is called when the picture isn't needed any more.
    func add(_ picture: CVPixelBuffer, at frame: Int, isFree: @escaping () -> Void) {
        let number = added
        added += 1
        let (session, queue) = encoders[number / Self.piece % encoders.count]
        let isFirst = number % Self.piece == 0
        queue.async { [self] in
            let options = isFirst ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
            VTCompressionSessionEncodeFrame(
                session, imageBuffer: picture, presentationTimeStamp: CMTime(value: CMTimeValue(frame), timescale: fps), duration: .invalid,
                frameProperties: options, infoFlagsOut: nil
            ) { [self] status, _, sample in
                isFree()
                guard let sample else { fatalError("frame \(frame) could not be encoded: \(status)") }
                writing.async { [self] in
                    done[number] = sample
                    while let next = done.removeValue(forKey: written) { write(next) }
                }
            }
            // It holds back pictures otherwise, and the others would wait for them.
            if number % Self.piece == Self.piece - 1 { VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid) }
        }
    }

    private func write(_ sample: CMSampleBuffer) {
        written += 1
        if input == nil {
            let new = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: CMSampleBufferGetFormatDescription(sample))
            new.mediaTimeScale = fps
            writer.add(new)
            writer.startWriting()
            writer.startSession(atSourceTime: .zero)
            input = new
        }
        while !input!.isReadyForMoreMediaData { usleep(100) }
        if !input!.append(sample) { fatalError("video: \(String(describing: writer.error))") }
    }

    func finish(length: Int) {
        for (session, queue) in encoders { queue.sync { _ = VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid) } }
        writing.sync {}
        guard written == added else { fatalError("only \(written) of \(added) pictures are in the video") }
        input?.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(length), timescale: fps))
        let isDone = DispatchSemaphore(value: 0)
        writer.finishWriting { isDone.signal() }
        isDone.wait()
        if let error = writer.error { fatalError("video: \(error)") }
        encoders.forEach { VTCompressionSessionInvalidate($0.session) }
    }
}
