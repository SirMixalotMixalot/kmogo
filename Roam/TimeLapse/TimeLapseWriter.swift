import AVFoundation
import CoreImage

/// One picture on its way to the file. Nothing keeps it after that.
struct TimeLapseFrame: @unchecked Sendable {
    let buffer: CVPixelBuffer
    /// How far the camera already turned it, clockwise.
    var angle = TimeLapseAngle.usual
}

enum TimeLapseError: Error { case lowStorage, notWritten, unreadablePart }

/// Writes frames straight into silent 9:16 H.264 movies, one per uninterrupted stretch.
///
/// iOS takes the encoder away when Roam leaves the screen, so a stretch is closed then and a new
/// one starts on return. Each is also written in small fragments, so a crash loses only the last
/// 20 or so frames. `finish` joins the stretches without encoding them again.
actor TimeLapseWriter {
    static let size = CGSize(width: 1080, height: 1920)
    static let bitRate = 8_000_000
    static let lastFrameHold: TimeInterval = 1
    private static let timescale: CMTimeScale = 600

    private struct Part {
        let writer: AVAssetWriter
        let input: AVAssetWriterInput
        let adaptor: AVAssetWriterInputPixelBufferAdaptor
        var frames = 0
    }

    private let folder: URL
    private let freeSpace: @Sendable () -> Int64?
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var part: Part?
    private var ended = false

    init(folder: URL, freeSpace: @escaping @Sendable () -> Int64? = { TimeLapseStorage.freeSpace() }) {
        self.folder = folder
        self.freeSpace = freeSpace
    }

    func append(_ frame: TimeLapseFrame, badge: CGImage?) async throws {
        guard !ended else { return }
        if let free = freeSpace(), free < TimeLapseStorage.reserve { throw TimeLapseError.lowStorage }
        if await write(frame, badge: badge) { return }
        // The encoder was interrupted. What it saved stays; carry on in a new file.
        await close()
        guard !ended else { return }
        guard await write(frame, badge: badge) else { throw TimeLapseError.notWritten }
    }

    /// Ends the current stretch. The next frame starts another.
    func close() async { await close(holdingLastFrame: 0) }

    /// Ends the recording, holding the last frame long enough to read. Later frames are ignored.
    func end() async {
        ended = true
        await close(holdingLastFrame: Self.lastFrameHold)
    }

    private func close(holdingLastFrame hold: TimeInterval) async {
        guard let part else { return }
        self.part = nil
        guard part.writer.status == .writing else { return }
        part.input.markAsFinished()
        part.writer.endSession(atSourceTime: Self.time(part.frames) + CMTime(seconds: hold, preferredTimescale: Self.timescale))
        await part.writer.finishWriting()
    }

    private static func time(_ frames: Int) -> CMTime {
        CMTime(value: CMTimeValue(frames * Int(timescale) / TimeLapsePlan.framesPerSecond), timescale: timescale)
    }

    private func write(_ frame: TimeLapseFrame, badge: CGImage?) async -> Bool {
        do {
            if part == nil { part = try makePart() }
        } catch {
            return false
        }
        for _ in 0..<100 where part?.input.isReadyForMoreMediaData == false && part?.writer.status == .writing {
            try? await Task.sleep(for: .milliseconds(10))
        }
        guard let part, part.writer.status == .writing, part.input.isReadyForMoreMediaData,
              let pool = part.adaptor.pixelBufferPool else { return false }
        var output: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &output)
        guard let output else { return false }
        draw(frame, badge: badge, on: output)
        guard part.adaptor.append(output, withPresentationTime: Self.time(part.frames)) else { return false }
        self.part?.frames += 1
        return true
    }

    private func makePart() throws -> Part {
        let last = TimeLapseLibrary.parts(in: folder).last.flatMap { Int($0.deletingPathExtension().lastPathComponent) } ?? 0
        let url = folder.appendingPathComponent(String(format: "%05d.mov", last + 1))
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.movieFragmentInterval = Self.time(10)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(Self.size.width),
            AVVideoHeightKey: Int(Self.size.height),
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: Self.bitRate,
                AVVideoExpectedSourceFrameRateKey: TimeLapsePlan.framesPerSecond,
                AVVideoMaxKeyFrameIntervalKey: TimeLapsePlan.framesPerSecond,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                // Reordered frames would sit in the encoder until later ones arrive, seconds or minutes on.
                AVVideoAllowFrameReorderingKey: false
            ]
        ])
        input.expectsMediaDataInRealTime = true
        input.mediaTimeScale = Self.timescale
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(Self.size.width),
            kCVPixelBufferHeightKey as String: Int(Self.size.height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? TimeLapseError.notWritten }
        writer.startSession(atSourceTime: .zero)
        return Part(writer: writer, input: input, adaptor: adaptor)
    }

    /// Fills the frame, cropping the edges if the camera isn't 9:16, then adds the badge.
    private func draw(_ frame: TimeLapseFrame, badge: CGImage?, on output: CVPixelBuffer) {
        let bounds = CGRect(origin: .zero, size: Self.size)
        var image = CIImage(cvPixelBuffer: frame.buffer)
        let turn = TimeLapseAngle.correction(for: frame)
        // Core Image turns anticlockwise.
        if turn != 0 { image = image.transformed(by: CGAffineTransform(rotationAngle: -turn * .pi / 180)) }
        let scale = max(bounds.width / image.extent.width, bounds.height / image.extent.height)
        image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        image = image.transformed(by: CGAffineTransform(translationX: bounds.midX - image.extent.midX,
                                                        y: bounds.midY - image.extent.midY))
        if let badge {
            // High enough to clear the captions Instagram draws, and inside its 4:5 crop.
            let mark = CIImage(cgImage: badge).transformed(by: CGAffineTransform(translationX: 56, y: 420))
            image = mark.composited(over: image)
        }
        context.render(image, to: output, bounds: bounds, colorSpace: CGColorSpace(name: CGColorSpace.itur_709))
    }

    // MARK: Finishing

    enum Outcome { case ready, tooShort }

    /// Joins the parts into one MP4. Safe to repeat if it's cut off or fails: a part is deleted only
    /// once every part is in the video.
    static func finish(_ folder: URL) async throws -> Outcome {
        // It may have moved to an account while waiting its turn.
        guard FileManager.default.fileExists(atPath: folder.path) else { throw TimeLapseError.unreadablePart }
        let video = TimeLapseLibrary.video(in: folder), parts = TimeLapseLibrary.parts(in: folder)
        let movie = AVMutableComposition()
        guard let output = movie.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw TimeLapseError.notWritten
        }
        var end = CMTime.zero, isComplete = true
        for url in parts {
            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let range = try? await track.load(.timeRange) {
                try output.insertTimeRange(range, of: track, at: end)
                end = end + range.duration
            } else if try wasCutOffAtTheStart(url) {
                isComplete = false
            } else {
                throw TimeLapseError.unreadablePart
            }
        }
        guard end.seconds >= TimeLapsePlan.shortest else { return .tooShort }
        guard let export = AVAssetExportSession(asset: movie, presetName: AVAssetExportPresetPassthrough) else {
            throw TimeLapseError.notWritten
        }
        let draft = folder.appendingPathComponent("draft.mp4")
        try? FileManager.default.removeItem(at: draft)
        export.outputURL = draft
        export.outputFileType = .mp4
        export.shouldOptimizeForNetworkUse = true
        await export.export()
        guard export.status == .completed else { throw export.error ?? TimeLapseError.notWritten }
        try FileManager.default.moveItem(at: draft, to: video)
        if isComplete { for url in parts { try? FileManager.default.removeItem(at: url) } }
        return .ready
    }

    /// Whether a crash came before the part's first fragment. Such a movie never got its index, so no later
    /// try could read it. Anything else that won't open might, and must not be mistaken for this.
    private static func wasCutOffAtTheStart(_ url: URL) throws -> Bool {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let length = try file.seekToEnd()
        var offset: UInt64 = 0
        while offset < length {
            try file.seek(toOffset: offset)
            guard let header = try file.read(upToCount: 16), header.count >= 8 else { return true }
            func number(_ bytes: Range<Int>) -> UInt64 { header[bytes].reduce(0) { $0 << 8 | UInt64($1) } }
            let type = String(decoding: header[4..<8], as: UTF8.self)
            guard ["ftyp", "wide", "free", "skip", "mdat"].contains(type) else { return false }
            let size = number(0..<4) == 1 && header.count == 16 ? number(8..<16) : number(0..<4)
            guard size >= 8, size <= length else { return true } // Still being written when it stopped.
            offset += size
        }
        return true
    }
}
