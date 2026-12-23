import AVFoundation
import SwiftUI
import XCTest
@testable import Roam

@MainActor
final class TimeLapseTests: XCTestCase {
    /// Draws a new colour for each frame, and counts how often it was asked and switched on.
    private final class Source: TimeLapseSource {
        let preview = UIView()
        var onInterruption: ((TimeLapseInterruption?) -> Void)?
        var isRunning = false
        var isSilent = false
        var asked = 0
        var demo: TimeLapseDemoSource?
        func setRunning(_ running: Bool) { isRunning = running }
        func flip() {}
        func frame(within seconds: TimeInterval) async -> TimeLapseFrame? {
            guard !isSilent else { return nil }
            asked += 1
            if let demo { return await demo.frame(within: seconds) }
            return TimeLapseTests.frame(asked)
        }
    }

    static func frame(_ number: Int, size: CGSize = CGSize(width: 270, height: 480)) -> TimeLapseFrame? {
        TimeLapseDemoSource.buffer(size: size) { size in
            UIColor(hue: Double(number % 40) / 40, saturation: 0.7, brightness: 0.8, alpha: 1).setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
        }.map { TimeLapseFrame(buffer: $0) }
    }

    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private lazy var now = start
    private var folder: URL!
    private var library: TimeLapseLibrary!
    private var store: AppStore!
    private var recorder: TimeLapseRecorder!
    private var source = Source()
    private var free: Int64 = 50_000_000_000
    private var allowed = true
    private let account = UUID()

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        library = TimeLapseLibrary(root: folder.appendingPathComponent("TimeLapses", isDirectory: true))
        store = AppStore(fileURL: nil, routeProvider: { a, b in RouteResult(path: [a, b], km: 100, mode: .foot) },
                         placeNamer: { _ in nil }, notificationsEnabled: false)
        store.clock = { [unowned self] in now }
        store.completeOnboarding(name: "Private Nickname", home: Cities.waterloo, pace: 360)
        await store.setDestination(Cities.city(id: "toronto")!)
        makeRecorder()
        Diagnostics.shared.clear()
    }

    override func tearDown() async throws {
        await recorder.closing?.value
        try? FileManager.default.removeItem(at: folder)
        Diagnostics.shared.clear()
    }

    /// A new recorder over the same files is what a relaunch looks like.
    private func makeRecorder() {
        let space = free
        recorder = TimeLapseRecorder(library: library, makeSource: { [unowned self] in source },
                                     authorize: { [unowned self] in allowed }, freeSpace: { space },
                                     clock: { [unowned self] in now }, runsItself: false)
    }

    private func follow(account: UUID? = nil) {
        recorder.follow(TimeLapseContext(account: account ?? self.account, run: store.state.activeRun,
                                         finished: store.state.runs.map { .init(start: $0.startDate, studied: $0.duration) }))
    }

    /// Runs the clock second by second, as the run screen does.
    private func study(seconds: Int) async {
        for _ in 0..<seconds {
            now += 1
            store.tick()
            follow()
            await recorder.step()
        }
    }

    private func settle() async {
        while let work = recorder.closing {
            await work.value
            if work == recorder.closing { break }
        }
    }

    private func finishedVideo() async throws -> URL {
        follow()
        await settle()
        let record = try XCTUnwrap(store.state.runs.first)
        guard case .ready(let url, _, _) = recorder.result(for: record) else {
            struct NoVideo: Error { let result: TimeLapseRecorder.Result }
            throw NoVideo(result: recorder.result(for: record))
        }
        return url
    }

    private func files() -> [String] {
        (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
            .filter { !$0.hasDirectoryPath }.map(\.lastPathComponent).sorted()
    }

    private func length(_ url: URL) async throws -> TimeInterval { try await AVURLAsset(url: url).load(.duration).seconds }

    // MARK: Interval

    func testAnySessionBecomesAShortVideo() {
        XCTAssertEqual(TimeLapsePlan.interval(forStudy: 3600), 6)
        XCTAssertEqual(TimeLapsePlan.interval(forStudy: 8 * 3600), 32)
        XCTAssertEqual(TimeLapsePlan.interval(forStudy: 360), 2, "Short runs stop at the smallest interval")
        XCTAssertEqual(TimeLapsePlan.interval(forStudy: 0), 2)
        for minutes in stride(from: 45.0, through: 600, by: 5) {
            let video = minutes * 60 / TimeLapsePlan.interval(forStudy: minutes * 60) / Double(TimeLapsePlan.framesPerSecond)
            XCTAssertTrue((15...31).contains(video), "\(minutes) min became \(video) s")
        }
    }

    // MARK: Video file

    func testAVideoIsSilentVerticalH264OfTheRightLength() async throws {
        source.demo = TimeLapseDemoSource()
        store.startRun(km: 10) // One hour.
        follow()
        await recorder.start()
        XCTAssertEqual(recorder.interval, 6)
        // Drawing an hour of pictures can take ten minutes on GitHub's machines, so only the proof does that.
        let wholeHour = ProcessInfo.processInfo.environment["ROAM_LAPSE_PROOF"] != nil
        await study(seconds: wholeHour ? 3600 : 600)
        XCTAssertEqual(store.state.activeRun == nil, wholeHour)
        if !wholeHour { store.finishRun(completed: false) }
        let url = try await finishedVideo()
        let asset = AVURLAsset(url: url)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertTrue(audio.isEmpty)
        let videos = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(videos.count, 1)
        let track = try XCTUnwrap(videos.first)
        let size = try await track.load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 1080, height: 1920))
        let codec = try await track.load(.formatDescriptions).first?.mediaSubType
        XCTAssertEqual(codec, .h264)
        let seconds = try await length(url)
        XCTAssertEqual(seconds, wholeHour ? 21 : 100.0 / 30 + 1, accuracy: 0.1, "One frame every 6 seconds, 30 a second, then the last one held")
        XCTAssertEqual(files(), ["Roam time-lapse.mp4", "clip.json"], "The parts are gone")
        let playable = try await asset.load(.isPlayable)
        XCTAssertTrue(playable)
        let metadata = try await asset.load(.metadata)
        XCTAssertTrue(metadata.isEmpty, "Nothing describes who or where")
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        XCTAssertLessThan(try XCTUnwrap(attributes[.size] as? Int), 40_000_000)
        try keepProof(url)
    }

    func testEveryPictureIsReadableAndLeftoverPartsAreJoinedInOrder() async throws {
        let parts = folder.appendingPathComponent("parts", isDirectory: true)
        try FileManager.default.createDirectory(at: parts, withIntermediateDirectories: true)
        let writer = TimeLapseWriter(folder: parts)
        for number in 0..<30 { try await writer.append(XCTUnwrap(Self.frame(number)), badge: nil) }
        await writer.close()
        for number in 30..<75 { try await writer.append(XCTUnwrap(Self.frame(number)), badge: nil) }
        // What a crash leaves behind: a file nobody finished.
        let open = try XCTUnwrap(TimeLapseLibrary.parts(in: parts).last)
        let crashed = folder.appendingPathComponent("crashed", isDirectory: true)
        try FileManager.default.createDirectory(at: crashed, withIntermediateDirectories: true)
        for _ in 0..<100 {
            if let track = try? await AVURLAsset(url: open).loadTracks(withMediaType: .video).first,
               let range = try? await track.load(.timeRange), range.duration.seconds > 0.9 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        for part in TimeLapseLibrary.parts(in: parts) {
            try FileManager.default.copyItem(at: part, to: crashed.appendingPathComponent(part.lastPathComponent))
        }
        try Data().write(to: crashed.appendingPathComponent("00009.mov"))
        let outcome = try await TimeLapseWriter.finish(crashed)
        XCTAssertEqual(outcome, .ready)
        let video = TimeLapseLibrary.video(in: crashed)
        let seconds = try await length(video)
        XCTAssertGreaterThan(seconds, 1.9, "The closed part and most of the open one survive")
        XCTAssertLessThanOrEqual(seconds, 2.55)
        XCTAssertEqual(TimeLapseLibrary.parts(in: crashed).count, 3, "Nothing is deleted unless all of it was used")
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: video))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        for time in [0, 0.5, 1.2, 1.8] {
            let image = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
            XCTAssertEqual(image.width, 1080)
        }
        await writer.end()
    }

    func testNoFrameIsKeptOnceItIsWritten() async throws {
        final class Marker: NSObject {}
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let writer = TimeLapseWriter(folder: folder), markers = NSHashTable<Marker>.weakObjects()
        for number in 0..<60 {
            let frame = try XCTUnwrap(Self.frame(number)), marker = Marker()
            markers.add(marker)
            CVBufferSetAttachment(frame.buffer, "marker" as CFString, marker, .shouldNotPropagate)
            try await writer.append(frame, badge: nil)
        }
        for _ in 0..<100 where !markers.allObjects.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(markers.allObjects.count, 0, "Still recording, yet holding no pictures")
        await writer.end()
    }

    func testStorageFillingUpKeepsWhatWasRecorded() async throws {
        store.startRun(km: 10)
        follow()
        await recorder.start()
        await study(seconds: 300)
        await recorder.closing?.value
        free = 1_000
        makeRecorder()
        follow()
        await recorder.start()
        XCTAssertFalse(recorder.isRecording, "It won't start without room")
        XCTAssertNotNil(recorder.notice)
        let writer = TimeLapseWriter(folder: folder, freeSpace: { 1_000 })
        do {
            try await writer.append(XCTUnwrap(Self.frame(1)), badge: nil)
            XCTFail("Wrote to a full phone")
        } catch TimeLapseError.lowStorage {}
    }

    // MARK: Following the run

    func testBreaksAddNothingAndTheVideoContinues() async throws {
        store.startRun(km: 10)
        follow()
        await recorder.start()
        await study(seconds: 600)
        let before = source.asked
        XCTAssertEqual(before, 101, "One at the start, then every six seconds")
        store.pauseRun()
        follow()
        XCTAssertEqual(recorder.status, .paused("You’re on a break"))
        XCTAssertFalse(source.isRunning, "The camera is off on a break")
        await study(seconds: 300)
        XCTAssertEqual(source.asked, before)
        store.resumeRun()
        follow()
        XCTAssertEqual(recorder.status, .recording)
        XCTAssertTrue(source.isRunning)
        await study(seconds: 600)
        XCTAssertEqual(source.asked, before + 100)
        store.finishRun(completed: false)
        let seconds = try await length(finishedVideo())
        XCTAssertEqual(seconds, 201.0 / 30 + 1, accuracy: 0.2)
    }

    func testAScheduledBreakStopsFramesBeforeItIsNoticed() async throws {
        store.startRun(km: 10, pomodoro: Pomodoro())
        follow()
        await recorder.start()
        await study(seconds: 25 * 60 - 1)
        let before = source.asked
        now += 30 // Nothing has ticked yet.
        await recorder.step()
        XCTAssertEqual(source.asked, before)
        store.tick()
        follow()
        XCTAssertEqual(recorder.status, .paused("You’re on a break"))
    }

    func testLeavingAndInterruptionsPauseThenContinueTheSameVideo() async throws {
        store.startRun(km: 10)
        follow()
        await recorder.start()
        await study(seconds: 300)
        recorder.scenePhaseChanged(to: .inactive)
        await study(seconds: 12)
        XCTAssertEqual(source.asked, 51, "Nothing is taken while Roam is covered")
        recorder.scenePhaseChanged(to: .background)
        XCTAssertFalse(source.isRunning)
        XCTAssertEqual(recorder.status, .paused("Roam isn’t on screen"))
        now += 600
        recorder.scenePhaseChanged(to: .active)
        XCTAssertEqual(recorder.status, .recording)
        XCTAssertNotNil(recorder.notice)
        await study(seconds: 300)
        source.onInterruption?(.inUse)
        source.isSilent = true
        XCTAssertEqual(recorder.status, .paused(TimeLapseInterruption.inUse.message))
        let before = source.asked
        await study(seconds: 60)
        XCTAssertEqual(source.asked, before)
        XCTAssertEqual(recorder.status, .paused(TimeLapseInterruption.inUse.message), "Still says why")
        source.isSilent = false
        source.onInterruption?(nil)
        await study(seconds: 60)
        XCTAssertGreaterThan(source.asked, before)
        store.finishRun(completed: false)
        let url = try await finishedVideo()
        XCTAssertEqual(files().filter { $0.hasSuffix("mp4") }.count, 1)
        let seconds = try await length(url)
        XCTAssertEqual(seconds, Double(source.asked) / 30 + 1, accuracy: 0.3)
    }

    func testASilentCameraSaysSoAndRecovers() async {
        store.startRun(km: 10)
        follow()
        await recorder.start()
        source.isSilent = true
        await study(seconds: 5)
        XCTAssertEqual(recorder.status, .paused(TimeLapseInterruption.unavailable.message))
        source.isSilent = false
        await study(seconds: 2)
        XCTAssertEqual(recorder.status, .recording)
    }

    func testRecordingRecoversWhenNobodySaysTheInterruptionEnded() async throws {
        for reason in [TimeLapseInterruption.inUse, .tooHot, .unavailable] {
            store.startRun(km: 10)
            follow()
            await recorder.start()
            await study(seconds: 60)
            source.onInterruption?(reason)
            source.isSilent = true
            await study(seconds: 30)
            XCTAssertEqual(recorder.status, .paused(reason.message))
            // Roam itself stops and starts the camera, and no "ended" event ever comes.
            store.pauseRun()
            follow()
            XCTAssertFalse(source.isRunning)
            store.resumeRun()
            follow()
            source.isSilent = false
            let before = source.asked
            await study(seconds: 1)
            XCTAssertEqual(recorder.status, .recording)
            await study(seconds: 60)
            XCTAssertGreaterThanOrEqual(source.asked, before + 10)
            store.finishRun(completed: false)
            _ = try await finishedVideo()
        }
    }

    func testTheCameraIsOffAtOnceUnlessALastPictureIsNeeded() async {
        store.startRun(km: 10)
        follow()
        await recorder.start()
        await study(seconds: 60)
        XCTAssertTrue(source.isRunning)
        recorder.stop()
        XCTAssertFalse(source.isRunning, "Before anything is saved")
        await recorder.start()
        XCTAssertTrue(source.isRunning)
        recorder.stop(deleting: true)
        XCTAssertFalse(source.isRunning)
        await recorder.start()
        source.onInterruption?(.inUse)
        store.finishRun(completed: false)
        follow()
        XCTAssertFalse(source.isRunning, "An interrupted camera has no last picture to give")
        await settle()
        store.startRun(km: 10)
        follow()
        await recorder.start()
        store.finishRun(completed: false)
        follow()
        await settle()
        XCTAssertFalse(source.isRunning)
    }

    func testACameraThatKeepsFailingIsNotRetriedForever() {
        var retry = TimeLapseRetry()
        XCTAssertEqual([retry.next(), retry.next(), retry.next(), retry.next(), retry.next()], [1, 2, 4, nil, nil])
        retry.reset()
        XCTAssertEqual(retry.next(), 1)
    }

    // MARK: Which way is up

    func testTheFrontCameraAngleDoesNotDependOnHowThePhoneIsHeld() {
        // Portrait, both landscapes, upside down: what the two cameras report on most iPhones.
        for (front, back) in [(90, 90), (180, 0), (0, 180), (270, 270)] as [(CGFloat, CGFloat)] {
            XCTAssertEqual(TimeLapseAngle.portrait(front: front, back: back), 90)
            // The same with a front camera mounted in portrait.
            XCTAssertEqual(TimeLapseAngle.portrait(front: (front + 270).truncatingRemainder(dividingBy: 360), back: back), 0)
        }
        // Read before the phone knows how it is held: fall back to the usual angle, never upside down.
        XCTAssertEqual(TimeLapseAngle.portrait(front: 0, back: 0), 90)
        XCTAssertEqual(TimeLapseAngle.portrait(front: 180, back: 90), 90)
    }

    /// Draws an upright scene, red at the top and blue at the bottom, then turns it as a camera would.
    private func turned(_ degrees: CGFloat, angle: CGFloat) throws -> TimeLapseFrame {
        let isSideways = Int(abs(degrees)) % 180 == 90
        let size = isSideways ? CGSize(width: 480, height: 270) : CGSize(width: 270, height: 480)
        let buffer = TimeLapseDemoSource.buffer(size: size) { size in
            let context = UIGraphicsGetCurrentContext()!
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.rotate(by: degrees * .pi / 180) // Clockwise, because y points down here.
            UIColor.red.setFill()
            context.fill(CGRect(x: -135, y: -240, width: 270, height: 240))
            UIColor.blue.setFill()
            context.fill(CGRect(x: -135, y: 0, width: 270, height: 240))
        }
        return TimeLapseFrame(buffer: try XCTUnwrap(buffer), angle: angle)
    }

    func testASidewaysFrameIsTurnedUprightInsteadOfCropped() async throws {
        // Already upright; turned a quarter too far, either way; and not turned when it should have been.
        for (number, frame) in try [turned(0, angle: 90), turned(90, angle: 90), turned(270, angle: 270), turned(270, angle: 0)].enumerated() {
            let folder = folder.appendingPathComponent("turn-\(number)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let writer = TimeLapseWriter(folder: folder)
            for _ in 0..<3 { try await writer.append(frame, badge: nil) }
            await writer.end()
            let part = try XCTUnwrap(TimeLapseLibrary.parts(in: folder).first)
            let image = try await AVAssetImageGenerator(asset: AVURLAsset(url: part)).image(at: .zero).image
            var pixels = [UInt8](repeating: 0, count: 2 * 4)
            let context = CGContext(data: &pixels, width: 1, height: 2, bitsPerComponent: 8, bytesPerRow: 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 2))
            XCTAssertGreaterThan(pixels[0], 200, "Case \(number): red at the top")
            XCTAssertLessThan(pixels[2], 60)
            XCTAssertLessThan(pixels[4], 60)
            XCTAssertGreaterThan(pixels[6], 200, "Case \(number): blue at the bottom")
        }
    }

    // MARK: Parts that won't open

    func testAPartThatWontOpenIsKeptForAnotherTry() async throws {
        store.startRun(km: 10)
        follow()
        await recorder.start()
        await study(seconds: 300)
        recorder.stop()
        await settle()
        let clip = try XCTUnwrap(recorder.clips.first)
        let parts = library.folder(for: clip, account: account)
        let good = try XCTUnwrap(TimeLapseLibrary.parts(in: parts).first)
        let damaged = parts.appendingPathComponent("00002.mov"), healthy = try Data(contentsOf: good)
        try Data(healthy.reversed()).write(to: damaged)
        store.finishRun(completed: false)
        follow()
        await settle()
        let record = try XCTUnwrap(store.state.runs.first)
        XCTAssertEqual(recorder.result(for: record), .failed)
        XCTAssertEqual(try Data(contentsOf: good), healthy)
        XCTAssertEqual(TimeLapseLibrary.parts(in: parts).count, 2)
        XCTAssertNil(library.video(for: clip, account: account))
        // It opens the next time.
        try healthy.write(to: damaged)
        recorder.retry(record)
        let seconds = try await length(finishedVideo())
        XCTAssertGreaterThan(seconds, 4)
        XCTAssertEqual(TimeLapseLibrary.parts(in: parts), [], "Everything is in the video now")
    }

    func testACrashAtAnyMomentNeverBlocksTheRestOfTheVideo() async throws {
        let live = folder.appendingPathComponent("live", isDirectory: true)
        try FileManager.default.createDirectory(at: live, withIntermediateDirectories: true)
        let writer = TimeLapseWriter(folder: live)
        for number in 0..<30 { try await writer.append(XCTUnwrap(Self.frame(number)), badge: nil) }
        await writer.close()
        for number in 0..<36 {
            try await writer.append(XCTUnwrap(Self.frame(number)), badge: nil)
            guard number % 5 == 0 else { continue }
            try await Task.sleep(for: .milliseconds(100))
            let copy = folder.appendingPathComponent("crash-\(number)", isDirectory: true)
            try FileManager.default.copyItem(at: live, to: copy)
            let outcome = try await TimeLapseWriter.finish(copy)
            XCTAssertEqual(outcome, .ready, "Crashed after \(number + 1) frames")
            let seconds = try await length(TimeLapseLibrary.video(in: copy))
            XCTAssertGreaterThanOrEqual(seconds, 0.99)
        }
        await writer.end()
    }

    // MARK: Music

    func testWatchingAVideoLetsMusicPlay() {
        TimeLapseAudio.mixWithOthers()
        XCTAssertEqual(AVAudioSession.sharedInstance().category, .ambient, "Mixes with other apps")
    }

    func testNothingIsTakenUnlessTheIndicatorIsOnScreen() async {
        store.startRun(km: 10)
        follow()
        await recorder.start()
        recorder.setOnScreen(false)
        await study(seconds: 30)
        XCTAssertEqual(source.asked, 0)
        XCTAssertFalse(source.isRunning)
        recorder.setOnScreen(true)
        await study(seconds: 1)
        XCTAssertEqual(source.asked, 1)
    }

    func testClosingRoamMidRunKeepsTheVideoButNotTheCamera() async throws {
        store.startRun(km: 10)
        follow()
        await recorder.start()
        await study(seconds: 300)
        recorder.scenePhaseChanged(to: .inactive)
        try await Task.sleep(for: .seconds(2)) // Time to save what there is.
        source = Source()
        makeRecorder()
        follow()
        XCTAssertFalse(recorder.isRecording, "A relaunch never turns the camera on by itself")
        XCTAssertTrue(recorder.canContinue)
        await recorder.start()
        XCTAssertEqual(recorder.interval, 6)
        await study(seconds: 300)
        store.finishRun(completed: false)
        let seconds = try await length(finishedVideo())
        XCTAssertEqual(seconds, 101.0 / 30 + 1, accuracy: 0.3)
    }

    func testARunThatEndsWhileRoamIsClosedStillGetsItsVideo() async throws {
        store.startRun(km: 10)
        follow()
        await recorder.start()
        await study(seconds: 300)
        recorder.scenePhaseChanged(to: .inactive)
        try await Task.sleep(for: .seconds(2)) // Time to save what there is.
        makeRecorder()
        now += 7200
        store.tick()
        let seconds = try await length(finishedVideo())
        XCTAssertEqual(seconds, 50.0 / 30, accuracy: 0.2)
    }

    /// SwiftUI only redraws when something the summary read has changed, so follow the result the same way.
    func testTheSummaryOnScreenHearsWhenTheVideoIsReady() async throws {
        store.startRun(km: 10)
        follow()
        await recorder.start()
        await study(seconds: 120)
        store.finishRun(at: now, completed: false)
        follow()
        let record = try XCTUnwrap(store.state.runs.max { $0.startDate < $1.startDate })
        let recorder = recorder!
        var shown = TimeLapseRecorder.Result.none
        func draw() {
            shown = withObservationTracking { recorder.result(for: record) } onChange: { Task { @MainActor in draw() } }
        }
        draw()
        guard case .preparing = shown else { return XCTFail("\(shown)") }
        await settle()
        for _ in 0..<20 { await Task.yield() }
        guard case .ready = shown else { return XCTFail("Still shows \(shown)") }
    }

    func testStoppingEarlyKeepsOrDeletesTheVideo() async throws {
        store.startRun(km: 10)
        follow()
        await recorder.start()
        await study(seconds: 300)
        recorder.stop()
        XCTAssertFalse(recorder.isRecording)
        await settle()
        XCTAssertFalse(source.isRunning)
        XCTAssertTrue(recorder.canContinue)
        await recorder.start()
        recorder.stop(deleting: true)
        await settle()
        XCTAssertEqual(files(), [])
        XCTAssertNotNil(store.state.activeRun)
        store.finishRun(completed: false)
        follow()
        await settle()
        XCTAssertEqual(recorder.result(for: try XCTUnwrap(store.state.runs.first)), .none)
    }

    func testAFewSecondsLeaveNothingBehind() async throws {
        store.startRun(km: 10)
        follow()
        await recorder.start()
        store.pauseRun()
        follow()
        store.finishRun(completed: false)
        follow()
        await settle()
        XCTAssertEqual(recorder.result(for: try XCTUnwrap(store.state.runs.first)), .tooShort)
        XCTAssertEqual(files(), [])
    }

    func testADeniedCameraLeavesNoFiles() async {
        allowed = false
        store.startRun(km: 10)
        follow()
        await recorder.start()
        XCTAssertEqual(recorder.status, .off)
        XCTAssertNotNil(recorder.notice)
        XCTAssertEqual(files(), [])
        XCTAssertEqual(source.asked, 0)
    }

    func testTheTimerAndCreditAreTheSameWithOrWithoutAVideo() async throws {
        let plain = AppStore(fileURL: nil, routeProvider: { a, b in RouteResult(path: [a, b], km: 100, mode: .foot) },
                             placeNamer: { _ in nil }, notificationsEnabled: false)
        plain.clock = { [unowned self] in now }
        plain.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        await plain.setDestination(Cities.city(id: "toronto")!)
        plain.startRun(km: 5, studyGoal: "Biology")
        store.startRun(km: 5, studyGoal: "Biology")
        follow()
        await recorder.start()
        source.isSilent = true
        await study(seconds: 120)
        source.isSilent = false
        await study(seconds: 120)
        let recorded = try XCTUnwrap(store.state.activeRun), other = try XCTUnwrap(plain.state.activeRun)
        XCTAssertEqual(recorded.elapsed(at: now), other.elapsed(at: now))
        XCTAssertEqual(recorded.realEndDate, other.realEndDate)
        await study(seconds: 1560)
        plain.tick()
        await settle()
        let a = try XCTUnwrap(store.state.runs.first), b = try XCTUnwrap(plain.state.runs.first)
        XCTAssertEqual(a.duration, 1800)
        XCTAssertEqual(a.duration, b.duration)
        XCTAssertEqual(a.distanceKm, b.distanceKm)
        XCTAssertEqual(a.coins, b.coins)
        XCTAssertEqual(a.distractions, b.distractions)
        XCTAssertTrue(a.completed)
    }

    // MARK: Cleanup

    private func addClip(daysAgo: Double, account: UUID?) throws -> TimeLapseClip {
        let clip = TimeLapseClip(runID: UUID(), runStart: now.addingTimeInterval(-daysAgo * 86_400), interval: 6)
        try library.create(clip, account: account)
        try Data([1]).write(to: TimeLapseLibrary.video(in: library.folder(for: clip, account: account)))
        return clip
    }

    func testClipsGoWithTheirRunAndAfterFourteenDays() throws {
        let other = UUID()
        let kept = try addClip(daysAgo: 13, account: account), orphan = try addClip(daysAgo: 1, account: account)
        let old = try addClip(daysAgo: 15, account: account)
        let theirs = try addClip(daysAgo: 1, account: other)
        _ = try addClip(daysAgo: 15, account: other)
        XCTAssertNotNil(library.video(for: orphan, account: account))
        library.tidy(account: account, runStarts: [kept.runStart, old.runStart], now: now)
        XCTAssertEqual(library.clips(for: account), [kept])
        XCTAssertEqual(library.clips(for: other), [theirs], "Someone else's runs aren't known, only their age")
        library.removeAll(for: account)
        XCTAssertEqual(library.clips(for: account), [])
        XCTAssertEqual(library.clips(for: other), [theirs])
    }

    func testResettingProgressDeletesVideos() async throws {
        store.startRun(km: 10)
        follow()
        await recorder.start()
        await study(seconds: 300)
        store.finishRun(completed: false)
        _ = try await finishedVideo()
        store.resetProgress()
        follow()
        await settle()
        XCTAssertEqual(files(), [])
    }

    func testDeletingAVideoKeepsTheSession() async throws {
        store.startRun(km: 10)
        follow()
        await recorder.start()
        await study(seconds: 300)
        store.finishRun(completed: false)
        _ = try await finishedVideo()
        let record = try XCTUnwrap(store.state.runs.first)
        recorder.delete(record)
        XCTAssertEqual(recorder.result(for: record), .none)
        XCTAssertEqual(files(), [])
        XCTAssertEqual(store.state.runs.count, 1)
    }

    func testSwitchingAccountStopsTheCameraAndHidesTheVideo() async throws {
        store.startRun(km: 10)
        follow()
        await recorder.start()
        await study(seconds: 300)
        store.finishRun(completed: false)
        let record = try XCTUnwrap(store.state.runs.first)
        recorder.follow(TimeLapseContext(account: UUID()))
        XCTAssertFalse(recorder.isRecording)
        await settle()
        XCTAssertFalse(source.isRunning)
        XCTAssertEqual(recorder.result(for: record), .none)
        _ = try await finishedVideo() // Signing back in finishes it.
    }

    func testDeletedAccountsLoseTheirVideos() throws {
        let journey = folder.appendingPathComponent("roam-state-v2.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let local = AppStore(fileURL: journey, notificationsEnabled: false)
        _ = try addClip(daysAgo: 1, account: account)
        let guest = try addClip(daysAgo: 1, account: nil)
        local.removeAccountCache(for: account)
        XCTAssertEqual(library.clips(for: account), [])
        XCTAssertEqual(library.clips(for: nil), [guest])
    }

    func testImportingAGuestJourneyBringsItsVideos() async throws {
        let journey = folder.appendingPathComponent("roam-state-v2.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let local = AppStore(fileURL: journey, notificationsEnabled: false)
        let clip = try addClip(daysAgo: 1, account: nil)
        try local.useAccount(account, importGuestProgress: true)
        XCTAssertEqual(library.clips(for: account), [clip])
        XCTAssertNotNil(library.video(for: clip, account: account))
        XCTAssertEqual(library.clips(for: nil), [], "Deleting it later leaves no second copy")
        // Without an import, and for an account that already has a journey, a guest's videos stay put.
        try local.useAccount(nil)
        let another = try addClip(daysAgo: 1, account: nil)
        try local.useAccount(account, importGuestProgress: true)
        try local.useAccount(nil)
        try local.useAccount(UUID())
        XCTAssertEqual(library.clips(for: nil), [another])
    }

    func testVideosAreLeftOutOfBackups() throws {
        _ = try addClip(daysAgo: 0, account: account)
        let values = try library.root.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    // MARK: Privacy

    func testTheBadgeShowsOnlyRoamAndTimeStudied() {
        XCTAssertEqual(TimeLapseBadge.text(studied: 4_330), "1h 12m studied")
        XCTAssertNotNil(TimeLapseBadge.image(studied: 4_330))
    }

    func testTheAppExplainsTheCameraAndNeverAsksForTheMicrophone() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        let camera = try XCTUnwrap(info["NSCameraUsageDescription"] as? String)
        XCTAssertTrue(camera.contains("no sound"))
        XCTAssertNil(info["NSMicrophoneUsageDescription"])
        XCTAssertNil(info["NSPhotoLibraryUsageDescription"], "Adding to Photos needs no reading")
    }

    // MARK: Screens

    /// The real run screen, loop and summary with the demo camera. The images are attached for review.
    func testTheWholeFlowOnScreen() async throws {
        store.clock = Date.init
        store.redeem(code: AppStore.cheatCode)
        store.state.cheats.warp = 120
        let library = try XCTUnwrap(library)
        recorder = TimeLapseRecorder(library: library)
        let original = TimeLapseRecorder.shared
        TimeLapseRecorder.shared = recorder
        defer { TimeLapseRecorder.shared = original }
        store.startRun(km: 40, studyGoal: "Finish chapter four") // Two minutes of real time, so it can't end early.
        follow()
        let run = try XCTUnwrap(store.state.activeRun)
        try await attach("intro", TimeLapseIntro(recorder: recorder))
        try await attach("intro-large-text", TimeLapseIntro(recorder: recorder).dynamicTypeSize(.accessibility2))

        let window = try makeWindow(CGSize(width: 402, height: 874), ActiveRunView(run: run))
        try await attach("run-before", window)
        await recorder.start()
        XCTAssertEqual(recorder.status, .recording)
        try await Task.sleep(for: .seconds(4))
        try await attach("run-recording", window)
        XCTAssertNotNil(recorder.preview?.window, "The preview is on screen")
        store.pauseRun()
        follow()
        let paused = try XCTUnwrap(store.state.activeRun)
        let small = try makeWindow(CGSize(width: 375, height: 667), ActiveRunView(run: paused))
        try await attach("run-break-small-phone", small)
        small.isHidden = true
        let without = try makeWindow(CGSize(width: 375, height: 667), ActiveRunView(run: paused))
        TimeLapseRecorder.shared = original
        try await attach("run-break-small-phone-not-recording", without)
        without.isHidden = true
        TimeLapseRecorder.shared = recorder
        recorder.setOnScreen(true)
        store.resumeRun()
        follow()
        try await Task.sleep(for: .seconds(4))
        window.isHidden = true
        if store.state.activeRun != nil { store.finishRun(completed: false) }
        let url = try await finishedVideo()
        let seconds = try await length(url)
        XCTAssertGreaterThan(seconds, 1.5)
        let record = try XCTUnwrap(store.state.runs.first)
        for dark in [false, true] {
            let summary = RunSummaryView(record: record, isNew: false, onDone: {}, exporter: RecapExportStore(map: { _ in nil }))
            let window = try makeWindow(CGSize(width: 402, height: 1900), summary)
            window.overrideUserInterfaceStyle = dark ? .dark : .light
            try await attach(dark ? "summary-dark" : "summary", window)
            window.isHidden = true
        }
    }

    private func makeWindow(_ size: CGSize, _ view: some View) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = UIHostingController(rootView: view.environment(store).environment(GroupRunStore()).tint(Theme.orange))
        window.makeKeyAndVisible()
        return window
    }

    private func attach(_ name: String, _ view: some View) async throws {
        let window = try makeWindow(CGSize(width: 402, height: 560), view)
        try await attach(name, window)
        window.isHidden = true
    }

    private func attach(_ name: String, _ window: UIWindow) async throws {
        try await Task.sleep(for: .seconds(1.5))
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "time-lapse-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let path = ProcessInfo.processInfo.environment["ROAM_LAPSE_PROOF"] else { return }
        try image.pngData()?.write(to: URL(fileURLWithPath: path).appendingPathComponent("screen-\(name).png"))
    }

    // MARK: Proof

    /// Set ROAM_LAPSE_PROOF (through TEST_RUNNER_ROAM_LAPSE_PROOF) to keep a video and its frames.
    private func keepProof(_ url: URL) throws {
        let attachment = XCTAttachment(contentsOfFile: url)
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let path = ProcessInfo.processInfo.environment["ROAM_LAPSE_PROOF"] else { return }
        let target = URL(fileURLWithPath: path).appendingPathComponent("sample-one-hour.mp4")
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.copyItem(at: url, to: target)
    }
}
