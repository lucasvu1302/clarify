import AVFoundation
import AppKit
import CoreVideo
import SwiftUI

enum ShowcaseVideoError: Error, CustomStringConvertible {
    case writerStartFailed(String)
    case pixelBufferAllocationFailed
    case bitmapCaptureFailed(String, Int)
    case writerFinishFailed(String)
    case posterEncodingFailed(String)
    case beatFailed(String, Int, String)
    case verificationFailed(String, String)

    var description: String {
        switch self {
        case .writerStartFailed(let msg): "AVAssetWriter start failed: \(msg)"
        case .pixelBufferAllocationFailed: "CVPixelBuffer allocation failed"
        case .bitmapCaptureFailed(let slug, let frame): "Bitmap capture failed for \(slug) at frame \(frame)"
        case .writerFinishFailed(let msg): "AVAssetWriter finish failed: \(msg)"
        case .posterEncodingFailed(let slug): "PNG poster encoding failed for \(slug)"
        case .beatFailed(let slug, let frame, let reason): "Beat at frame \(frame) of \(slug) failed: \(reason)"
        case .verificationFailed(let slug, let reason): "Showcase clip \(slug) failed its check: \(reason)"
        }
    }
}

@MainActor
enum ShowcaseVideoRenderer {
    static let logicalWindowSize = NSSize(width: 1280, height: 720)
    static let outputWidth = 1600
    static let outputHeight = 900
    static let fps: Int32 = 30
    static let transitionBlendFrames = 8
    /// Capture scale, fixed so every frame is 2560x1440 whatever the attached displays' backing scale is.
    static let captureScale: CGFloat = 2
    /// How long the writer may refuse a frame, or a beat may wait for the stage, before the run fails.
    static let stallTimeout: TimeInterval = 10

    /// Spins the main run loop until `condition` holds or `timeout` passes; true when it held.
    static func waitUntil(timeout: TimeInterval = stallTimeout, _ condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while !condition() {
            if Date() >= deadline { return false }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        return true
    }

    final class OffscreenStageSession {
        let window: NSWindow
        private(set) var hostView: NSHostingView<AnyView>

        init<V: View>(rootView: V, settleSeconds: TimeInterval = 0.95) {
            let win = NSWindow(
                contentRect: NSRect(origin: .zero, size: ShowcaseVideoRenderer.logicalWindowSize),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            win.isReleasedWhenClosed = false
            win.backgroundColor = NSColor(srgbRed: 0.04, green: 0.06, blue: 0.12, alpha: 1.0)
            let host = NSHostingView(
                rootView: AnyView(
                    rootView
                        .transaction { $0.animation = nil }
                        .frame(
                            width: ShowcaseVideoRenderer.logicalWindowSize.width,
                            height: ShowcaseVideoRenderer.logicalWindowSize.height
                        )
                )
            )
            host.frame = NSRect(origin: .zero, size: ShowcaseVideoRenderer.logicalWindowSize)
            win.contentView = host
            win.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
            win.orderFrontRegardless()
            self.window = win
            self.hostView = host
            SnapshotRenderer.settle(settleSeconds)
        }

        func replaceRoot<V: View>(_ rootView: V, settleSeconds: TimeInterval = 0.95) {
            hostView.rootView = AnyView(
                rootView
                    .transaction { $0.animation = nil }
                    .frame(
                        width: ShowcaseVideoRenderer.logicalWindowSize.width,
                        height: ShowcaseVideoRenderer.logicalWindowSize.height
                    )
            )
            SnapshotRenderer.settle(settleSeconds)
        }

        /// Draws the stage at a fixed 2x scale, not the backing scale AppKit would pick from the attached displays.
        func captureCGImage() -> CGImage? {
            hostView.layoutSubtreeIfNeeded()
            let bounds = hostView.bounds
            guard
                let rep = NSBitmapImageRep(
                    bitmapDataPlanes: nil,
                    pixelsWide: Int(bounds.width * ShowcaseVideoRenderer.captureScale),
                    pixelsHigh: Int(bounds.height * ShowcaseVideoRenderer.captureScale),
                    bitsPerSample: 8,
                    samplesPerPixel: 4,
                    hasAlpha: true,
                    isPlanar: false,
                    colorSpaceName: .deviceRGB,
                    bytesPerRow: 0,
                    bitsPerPixel: 0
                )
            else {
                return nil
            }
            rep.size = bounds.size
            hostView.cacheDisplay(in: bounds, to: rep)
            return rep.cgImage
        }

        func close() {
            window.orderOut(nil)
            window.contentView = nil
            SnapshotRenderer.settle(0.05)
        }
    }

    /// A step of a clip's story at a frame. It throws when the stage is not where the step expects it (a scan orb
    /// that is missing, a gate with no scan waiting at it), so a clip that never reaches its results fails the run.
    struct BeatTrigger {
        let frame: Int
        let perform: () throws -> Void
    }

    static func recordClip(
        slug: String,
        outputDirectory: URL,
        totalFrames: Int,
        posterFrame: Int,
        session: OffscreenStageSession,
        triggers: [BeatTrigger] = [],
        stepFrame: (Int, Double, NSView) -> Void
    ) throws {
        let videoURL = outputDirectory.appendingPathComponent("\(slug).mp4")
        let posterURL = outputDirectory.appendingPathComponent("\(slug)-poster.png")
        try? FileManager.default.removeItem(at: videoURL)
        try? FileManager.default.removeItem(at: posterURL)

        let writer = try AVAssetWriter(outputURL: videoURL, fileType: .mp4)
        // The movie header goes first (what ffmpeg's +faststart did), so browsers start playing before the download
        // ends; H.264 High at about 3 Mbit/s keeps each 6 to 8 s clip near the size the site expects.
        writer.shouldOptimizeForNetworkUse = true
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: outputWidth,
            AVVideoHeightKey: outputHeight,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 3_000_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: 30,
                AVVideoExpectedSourceFrameRateKey: Int(fps),
            ],
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false

        let sourcePixelAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: outputWidth,
            kCVPixelBufferHeightKey as String: outputHeight,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: sourcePixelAttributes
        )

        writer.add(input)
        guard writer.startWriting() else {
            throw ShowcaseVideoError.writerStartFailed(writer.error?.localizedDescription ?? "unknown")
        }
        writer.startSession(atSourceTime: .zero)

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let triggersByFrame = Dictionary(uniqueKeysWithValues: triggers.map { ($0.frame, $0.perform) })

        var outgoingSnapshot: CGImage?
        var blendRemaining = 0
        var lastCapturedImage: CGImage?
        var wrotePoster = false

        for frameIndex in 0..<totalFrames {
            try autoreleasepool {
                let timeSeconds = Double(frameIndex) / Double(fps)

                if let trigger = triggersByFrame[frameIndex] {
                    outgoingSnapshot = lastCapturedImage
                    blendRemaining = outgoingSnapshot != nil ? transitionBlendFrames : 0
                    do {
                        try trigger()
                    } catch {
                        writer.cancelWriting()
                        throw error
                    }
                }

                stepFrame(frameIndex, timeSeconds, session.hostView)

                // A writer that failed never asks for more data, so a stopped writer or a long refusal ends the run.
                let ready = waitUntil { input.isReadyForMoreMediaData || writer.status != .writing }
                guard ready, writer.status == .writing else {
                    let reason = writer.error?.localizedDescription ?? (ready ? "writer stopped" : "writer stalled")
                    writer.cancelWriting()
                    throw ShowcaseVideoError.writerFinishFailed(reason)
                }

                guard let cgImage = session.captureCGImage() else {
                    writer.cancelWriting()
                    throw ShowcaseVideoError.bitmapCaptureFailed(slug, frameIndex)
                }
                lastCapturedImage = cgImage

                guard let pool = adaptor.pixelBufferPool else {
                    writer.cancelWriting()
                    throw ShowcaseVideoError.pixelBufferAllocationFailed
                }
                var maybeBuffer: CVPixelBuffer?
                let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &maybeBuffer)
                guard status == kCVReturnSuccess, let pixelBuffer = maybeBuffer else {
                    writer.cancelWriting()
                    throw ShowcaseVideoError.pixelBufferAllocationFailed
                }

                CVPixelBufferLockBaseAddress(pixelBuffer, [])
                guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer),
                    let ctx = CGContext(
                        data: baseAddress,
                        width: outputWidth,
                        height: outputHeight,
                        bitsPerComponent: 8,
                        bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                        space: colorSpace,
                        bitmapInfo: bitmapInfo
                    )
                else {
                    CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
                    writer.cancelWriting()
                    throw ShowcaseVideoError.pixelBufferAllocationFailed
                }

                let drawRect = CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight)
                ctx.interpolationQuality = .high

                if blendRemaining > 0, let previous = outgoingSnapshot {
                    let progress =
                        CGFloat(transitionBlendFrames - blendRemaining + 1)
                        / CGFloat(transitionBlendFrames + 1)
                    let smoothAlpha = progress * progress * (3.0 - 2.0 * progress)
                    ctx.draw(previous, in: drawRect)
                    ctx.saveGState()
                    ctx.setAlpha(smoothAlpha)
                    ctx.draw(cgImage, in: drawRect)
                    ctx.restoreGState()
                    blendRemaining -= 1
                    if blendRemaining == 0 {
                        outgoingSnapshot = nil
                    }
                } else {
                    ctx.draw(cgImage, in: drawRect)
                }

                if frameIndex == posterFrame {
                    guard let scaledImage = ctx.makeImage() else {
                        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
                        writer.cancelWriting()
                        throw ShowcaseVideoError.posterEncodingFailed(slug)
                    }
                    let posterRep = NSBitmapImageRep(cgImage: scaledImage)
                    posterRep.size = NSSize(width: outputWidth, height: outputHeight)
                    guard let pngData = posterRep.representation(using: .png, properties: [:]) else {
                        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
                        writer.cancelWriting()
                        throw ShowcaseVideoError.posterEncodingFailed(slug)
                    }
                    do {
                        try pngData.write(to: posterURL)
                    } catch {
                        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
                        writer.cancelWriting()
                        throw error
                    }
                    wrotePoster = true
                }
                CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

                let presentationTime = CMTime(value: Int64(frameIndex), timescale: fps)
                if !adaptor.append(pixelBuffer, withPresentationTime: presentationTime) {
                    writer.cancelWriting()
                    throw ShowcaseVideoError.writerFinishFailed(
                        writer.error?.localizedDescription ?? "append failed"
                    )
                }
            }
        }

        input.markAsFinished()
        let doneSemaphore = DispatchSemaphore(value: 0)
        writer.finishWriting {
            doneSemaphore.signal()
        }
        while doneSemaphore.wait(timeout: .now() + .milliseconds(10)) == .timedOut {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }

        guard writer.status == .completed else {
            throw ShowcaseVideoError.writerFinishFailed(writer.error?.localizedDescription ?? "incomplete")
        }
        guard wrotePoster, FileManager.default.fileExists(atPath: posterURL.path) else {
            throw ShowcaseVideoError.posterEncodingFailed(slug)
        }
        try ShowcaseClipCheck.verify(videoURL: videoURL, posterURL: posterURL, slug: slug, expectedFrames: totalFrames)
        print("showcase video \(slug) (\(totalFrames) frames, checked)")
    }
}

/// Reads a finished clip back with AVFoundation (in place of ffprobe): one H.264 video track of 1600x900 at 30 FPS
/// with the expected frame count, the movie header ahead of the media data, and a 1600x900 PNG poster.
@MainActor
enum ShowcaseClipCheck {
    @MainActor
    private final class Outcome {
        var result: Result<Void, any Error>?
    }

    static func verify(videoURL: URL, posterURL: URL, slug: String, expectedFrames: Int) throws {
        let outcome = Outcome()
        Task { @MainActor in
            do {
                try await check(videoURL: videoURL, slug: slug, expectedFrames: expectedFrames)
                outcome.result = .success(())
            } catch {
                outcome.result = .failure(error)
            }
        }
        guard ShowcaseVideoRenderer.waitUntil(timeout: 30, { outcome.result != nil }), let result = outcome.result
        else {
            throw ShowcaseVideoError.verificationFailed(slug, "reading the clip back timed out")
        }
        try result.get()
        try checkPoster(posterURL, slug: slug)
        try checkFastStart(videoURL, slug: slug)
    }

    private static func check(videoURL: URL, slug: String, expectedFrames: Int) async throws {
        let asset = AVURLAsset(url: videoURL)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard tracks.count == 1, let track = tracks.first else {
            throw ShowcaseVideoError.verificationFailed(slug, "\(tracks.count) video tracks")
        }
        let (size, rate, range, formats) = try await track.load(
            .naturalSize, .nominalFrameRate, .timeRange, .formatDescriptions)
        guard Int(size.width) == ShowcaseVideoRenderer.outputWidth,
            Int(size.height) == ShowcaseVideoRenderer.outputHeight
        else {
            throw ShowcaseVideoError.verificationFailed(slug, "size \(Int(size.width))x\(Int(size.height))")
        }
        guard abs(Double(rate) - Double(ShowcaseVideoRenderer.fps)) < 0.5 else {
            throw ShowcaseVideoError.verificationFailed(slug, "frame rate \(rate)")
        }
        let frames = Int((range.duration.seconds * Double(ShowcaseVideoRenderer.fps)).rounded())
        guard frames == expectedFrames else {
            throw ShowcaseVideoError.verificationFailed(slug, "\(frames) frames, expected \(expectedFrames)")
        }
        guard let format = formats.first, CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_H264 else {
            throw ShowcaseVideoError.verificationFailed(slug, "not H.264")
        }
    }

    private static func checkPoster(_ url: URL, slug: String) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int
        else {
            throw ShowcaseVideoError.verificationFailed(slug, "poster unreadable")
        }
        guard width == ShowcaseVideoRenderer.outputWidth, height == ShowcaseVideoRenderer.outputHeight else {
            throw ShowcaseVideoError.verificationFailed(slug, "poster \(width)x\(height)")
        }
    }

    /// The `moov` box must come before `mdat`, so a browser can start playing while the clip downloads.
    private static func checkFastStart(_ url: URL, slug: String) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        var offset = 0
        while offset + 8 <= data.count {
            let size = data[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) }
            let type = String(decoding: data[offset + 4..<offset + 8], as: UTF8.self)
            if type == "moov" { return }
            if type == "mdat" { break }
            guard size >= 8 else { break }
            offset += size
        }
        throw ShowcaseVideoError.verificationFailed(slug, "movie header after the media data")
    }
}
