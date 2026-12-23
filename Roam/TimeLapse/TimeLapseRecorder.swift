import Observation
import SwiftUI

/// Everything a time-lapse needs to know about the journey. It is read, never changed, so nothing
/// that happens to the camera or the file can touch the study timer or its credit.
struct TimeLapseContext: Equatable {
    struct Session: Equatable {
        var start: Date
        var studied: TimeInterval
    }

    var account: UUID?
    var run: ActiveRun?
    var finished: [Session] = []
}

@MainActor @Observable
final class TimeLapseRecorder {
    /// Tests replace it, so they never touch real videos.
    static var shared = TimeLapseRecorder(library: .standard)

    enum Status: Equatable {
        case off, starting, recording, paused(String)
    }

    /// What a session's summary should show.
    enum Result: Equatable {
        case none, preparing, tooShort, failed
        case ready(URL, deletedOn: Date, isDemo: Bool)
    }

    private struct Recording {
        let clip: TimeLapseClip
        let account: UUID?
        let source: any TimeLapseSource
        let writer: TimeLapseWriter
        var due: TimeInterval = 0
        var misses = 0
    }

    private(set) var status = Status.off
    /// Something worth telling the person: why it stopped, or that it carried on after a gap.
    private(set) var notice: String?
    private(set) var clips: [TimeLapseClip] = []
    private var context = TimeLapseContext()
    private var recording: Recording?
    private var interruption: TimeLapseInterruption?
    private var isActive = true
    private var isInBackground = false
    private var isOnScreen = true
    private var preparing: Set<UUID> = []
    private var failed: Set<UUID> = []
    private var tooShort: Date?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private(set) var closing: Task<Void, Never>?
    @ObservationIgnored private var attempt = 0

    private static let frameWait: TimeInterval = 3
    /// The run screen is already closing, so this is as long as the camera may stay on after it.
    private static let lastFrameWait: TimeInterval = 0.5

    @ObservationIgnored private let library: TimeLapseLibrary
    @ObservationIgnored private let makeSource: @MainActor () -> any TimeLapseSource
    @ObservationIgnored private let authorize: () async -> Bool
    @ObservationIgnored private let freeSpace: @Sendable () -> Int64?
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private let runsItself: Bool

    /// Tests pass `runsItself: false` and call `step()` with their own clock.
    init(library: TimeLapseLibrary, makeSource: @escaping @MainActor () -> any TimeLapseSource = TimeLapseSources.make,
         authorize: @escaping () async -> Bool = TimeLapseSources.authorize,
         freeSpace: @escaping @Sendable () -> Int64? = { TimeLapseStorage.freeSpace() },
         clock: @escaping () -> Date = Date.init, runsItself: Bool = true) {
        self.library = library
        self.makeSource = makeSource
        self.authorize = authorize
        self.freeSpace = freeSpace
        self.clock = clock
        self.runsItself = runsItself
    }

    var isRecording: Bool { recording != nil }
    var isDemo: Bool { recording?.clip.isDemo ?? TimeLapseSources.isDemo }
    var interval: TimeInterval { recording?.clip.interval ?? plannedInterval }
    var preview: UIView? { recording?.source.preview }
    /// Something was already recorded for this run, before it was stopped or Roam closed.
    var canContinue: Bool { context.run.map { run in clips.contains { $0.runID == run.id } } ?? false }

    private var plannedInterval: TimeInterval {
        TimeLapsePlan.interval(forStudy: context.run.map { $0.duration - $0.elapsed(at: clock()) } ?? 0)
    }

    func result(for record: RunRecord) -> Result {
        if let tooShort, abs(tooShort.timeIntervalSince(record.startDate)) < 0.001 { return .tooShort }
        guard let clip = clips.first(where: { $0.belongs(to: record.startDate) }) else { return .none }
        // Files can't be observed, and the clip looks the same before and after. Reading this is what
        // redraws the summary once the video is ready.
        if preparing.contains(clip.runID) { return .preparing }
        if let url = library.video(for: clip, account: context.account) {
            return .ready(url, deletedOn: TimeLapsePlan.expiry(of: clip), isDemo: clip.isDemo)
        }
        return failed.contains(clip.runID) ? .failed : .preparing
    }

    // MARK: Starting and stopping

    func start() async {
        guard status == .off, let run = context.run else { return }
        let account = context.account
        attempt += 1
        let current = attempt
        status = .starting
        notice = nil
        tooShort = nil
        let allowed = await authorize()
        await closing?.value
        // The run or account may have changed while iOS was asking.
        guard current == attempt, status == .starting else { return }
        guard context.run?.id == run.id, context.account == account else { return status = .off }
        guard allowed else {
            return stopped("Roam can’t use the camera. You can allow it under Roam in the Settings app, ideally after this session. Your timer isn’t affected.")
        }
        if let free = freeSpace(), free < TimeLapseStorage.reserve {
            return stopped("There isn’t enough free space on this iPhone for a time-lapse. Your timer isn’t affected.")
        }
        let clip = library.clips(for: account).first { $0.runID == run.id }
            ?? TimeLapseClip(runID: run.id, runStart: run.startDate, interval: plannedInterval, isDemo: TimeLapseSources.isDemo)
        do {
            try library.create(clip, account: account)
        } catch {
            Diagnostics.record(.timeLapse, error)
            return stopped("Roam couldn’t save a time-lapse. Your timer isn’t affected.")
        }
        let source = makeSource()
        source.onInterruption = { [weak self] in self?.interrupted($0) }
        interruption = nil
        recording = Recording(clip: clip, account: account, source: source,
                              writer: TimeLapseWriter(folder: library.folder(for: clip, account: account), freeSpace: freeSpace))
        clips = library.clips(for: account)
        refresh()
        HapticCue.started.play()
        if runsItself { runLoop() }
    }

    /// Ends recording but not the run. What was recorded waits for the summary unless it's thrown away.
    func stop(deleting: Bool = false) {
        guard isRecording else { return }
        HapticCue.paused.play()
        end(finalTime: nil, deleting: deleting)
        tidy()
    }

    func flip() { recording?.source.flip() }
    func dismissNotice() { notice = nil }

    func delete(_ record: RunRecord) {
        guard let clip = clips.first(where: { $0.belongs(to: record.startDate) }) else { return }
        library.remove(clip, account: context.account)
        clips = library.clips(for: context.account)
    }

    private func stopped(_ message: String) {
        status = .off
        notice = message
    }

    private func end(finalTime: TimeInterval?, deleting: Bool = false) {
        guard let recording else { return }
        // Finish on the session's full logged time, so the video and the summary agree.
        let lastBadge = status == .recording && isActive && !deleting
            ? finalTime.flatMap { TimeLapseBadge.image(studied: $0) } : nil
        if lastBadge == nil { recording.source.setRunning(false) }
        self.recording = nil
        status = .off
        let step = loop, library = library, id = recording.clip.runID
        loop?.cancel()
        loop = nil
        preparing.insert(id)
        closing = Task {
            // The camera goes off before anything else is waited for.
            let frame = lastBadge == nil ? nil : await recording.source.frame(within: Self.lastFrameWait)
            recording.source.setRunning(false)
            await step?.value
            if let frame { try? await recording.writer.append(frame, badge: lastBadge) }
            await recording.writer.end()
            if deleting { library.remove(recording.clip, account: recording.account) }
            preparing.remove(id)
            tidy()
        }
    }

    // MARK: Following the run

    func follow(_ next: TimeLapseContext) {
        if next.account != context.account { notice = nil; tooShort = nil }
        if next.run?.id != context.run?.id { notice = nil }
        context = next
        if status == .starting, next.run == nil { status = .off }
        if let recording, next.account != recording.account || next.run?.id != recording.clip.runID {
            let isSameAccount = next.account == recording.account
            end(finalTime: isSameAccount ? next.finished.first { recording.clip.belongs(to: $0.start) }?.studied : nil)
        }
        refresh()
        tidy()
    }

    func scenePhaseChanged(to phase: ScenePhase) {
        let wasInBackground = isInBackground
        isActive = phase == .active
        if phase == .background { isInBackground = true }
        if phase == .active { isInBackground = false }
        refresh()
        // iOS is about to take the encoder away, so save what there is while Roam still can.
        if !isActive, let writer = recording?.writer { saveBeforeLeaving(writer) }
        if isActive, wasInBackground {
            if status == .recording { notify("Time-lapse continued. The camera was off while you were away.") }
            failed = [] // iOS may have cut a video short; its parts are still here.
            tidy()
        }
    }

    /// The camera runs only while the recording indicator is on screen.
    func setOnScreen(_ onScreen: Bool) {
        isOnScreen = onScreen
        refresh()
    }

    private func saveBeforeLeaving(_ writer: TimeLapseWriter) {
        let save = Task { await writer.close() }
        // If it runs out of time, the file is still readable up to its last 20 or so frames.
        let extraTime = UIApplication.shared.beginBackgroundTask()
        Task {
            await save.value
            UIApplication.shared.endBackgroundTask(extraTime)
        }
    }

    private func interrupted(_ reason: TimeLapseInterruption?) {
        interruption = reason
        refresh()
    }

    private func refresh() {
        guard let recording, let run = context.run else { return }
        let next: Status
        if isInBackground || !isOnScreen { next = .paused("Roam isn’t on screen") }
        else if run.isPaused { next = .paused("You’re on a break") }
        else if let interruption { next = .paused(interruption.message) }
        else { next = .recording }
        if status != next { status = next }
        recording.source.setRunning(isCameraWanted)
    }

    private var isCameraWanted: Bool { !isInBackground && isOnScreen && context.run?.isPaused == false }

    private func notify(_ message: String) {
        notice = message
        Task {
            try? await Task.sleep(for: .seconds(8))
            if notice == message { notice = nil }
        }
    }

    // MARK: Frames

    private func runLoop() {
        loop = Task { [weak self] in
            while !Task.isCancelled, let self, let recording {
                await step()
                // Time warp shortens a session, so it's checked more often.
                let wait = recording.clip.interval / max(context.run?.warp ?? 1, 1)
                try? await Task.sleep(for: .seconds(min(1, max(0.25, wait))))
            }
        }
    }

    /// Takes a frame if enough study time has passed. Study time stands still on breaks, so they add nothing.
    func step() async {
        guard let recording, isActive, isCameraWanted, let run = context.run, run.backgroundedAt == nil else { return }
        let now = clock()
        let studied = run.elapsed(at: now)
        let isDue = studied >= recording.due
        // iOS doesn't always say when an interruption is over, so an interrupted camera is asked every time.
        guard now >= run.startDate, isDue || interruption != nil, run.nextBreakDate.map({ now < $0 }) ?? true else { return }
        let frame = await recording.source.frame(within: Self.frameWait)
        // It may have been stopped, paused or finished while the camera was answering.
        guard self.recording?.writer === recording.writer else { return }
        guard let frame else {
            guard status == .recording else { return }
            self.recording?.misses += 1
            if recording.misses >= 2 { interrupted(.unavailable) }
            return
        }
        if interruption != nil { interrupted(nil) }
        self.recording?.misses = 0
        guard isDue, status == .recording, isActive else { return }
        do {
            try await recording.writer.append(frame, badge: TimeLapseBadge.image(studied: studied))
        } catch {
            guard self.recording?.writer === recording.writer else { return }
            let isFull = if case TimeLapseError.lowStorage = error { true } else { false }
            Diagnostics.record(.timeLapse, .storage)
            end(finalTime: nil)
            notice = isFull ? "Time-lapse stopped because this iPhone is almost full. What was recorded is kept, and your timer isn’t affected."
                            : "Time-lapse stopped because it couldn’t be saved. Your timer isn’t affected."
            return
        }
        let next = recording.due + recording.clip.interval
        self.recording?.due = next > studied ? next : studied + recording.clip.interval
    }

    // MARK: Files

    /// Deletes clips that expired or lost their run, and turns finished recordings into videos.
    private func tidy() {
        let account = context.account
        var busy = preparing
        if let recording { busy.insert(recording.clip.runID) }
        library.tidy(account: account, runStarts: context.finished.map(\.start) + [context.run?.startDate].compactMap { $0 },
                     keeping: busy, now: clock())
        clips = library.clips(for: account)
        for clip in clips where !busy.contains(clip.runID) && !failed.contains(clip.runID)
            && context.finished.contains(where: { clip.belongs(to: $0.start) })
            && library.video(for: clip, account: account) == nil {
            prepare(clip, account: account)
        }
    }

    func retry(_ record: RunRecord) {
        guard let clip = clips.first(where: { $0.belongs(to: record.startDate) }) else { return }
        failed.remove(clip.runID)
        tidy()
    }

    private func prepare(_ clip: TimeLapseClip, account: UUID?) {
        preparing.insert(clip.runID)
        let folder = library.folder(for: clip, account: account)
        let previous = closing
        closing = Task {
            await previous?.value
            do {
                if try await TimeLapseWriter.finish(folder) == .tooShort {
                    library.remove(clip, account: account)
                    if context.account == account { tooShort = clip.runStart }
                }
            } catch {
                // The parts are still there, so it can be tried again now or at the next launch. If they
                // moved to an account with an imported journey, `tidy` carries on from the new place.
                if FileManager.default.fileExists(atPath: folder.path) {
                    Diagnostics.record(.timeLapse, .storage)
                    failed.insert(clip.runID)
                }
            }
            preparing.remove(clip.runID)
            // Reloads the clips, and removes this one if its run was reset meanwhile.
            tidy()
        }
    }
}

/// The only words ever drawn on a video: Roam and the time studied so far.
@MainActor
enum TimeLapseBadge {
    private static var last: (text: String, image: CGImage)?

    static func text(studied: TimeInterval) -> String { "\(Fmt.duration(studied)) studied" }

    static func image(studied: TimeInterval) -> CGImage? {
        let text = text(studied: studied)
        if let last, last.text == text { return last.image }
        let renderer = ImageRenderer(content: HStack(spacing: 10) {
            Wordmark(size: 15)
            Text(text).font(.system(size: 15, weight: .bold, design: .rounded)).monospacedDigit()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(.black.opacity(0.55), in: Capsule()))
        renderer.scale = 3
        guard let image = renderer.cgImage else { return nil }
        last = (text, image)
        return image
    }
}
