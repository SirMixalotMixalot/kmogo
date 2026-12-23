import AVKit
import Photos
import SwiftUI

// MARK: - Following the app

extension View {
    /// Keeps the recorder in step with the run, the account and whether Roam is on screen.
    func recordsTimeLapses(of store: AppStore) -> some View { modifier(TimeLapseFollower(store: store)) }

    /// Keeps a recording visible, and easy to stop, on sheets that cover the run.
    func timeLapseIndicator() -> some View {
        safeAreaInset(edge: .bottom) { TimeLapseSheetIndicator() }
    }
}

private struct TimeLapseFollower: ViewModifier {
    let store: AppStore
    @Environment(\.scenePhase) private var scenePhase

    private var context: TimeLapseContext {
        TimeLapseContext(account: store.accountID, run: store.state.activeRun,
                         finished: store.state.runs.map { .init(start: $0.startDate, studied: $0.duration) })
    }

    func body(content: Content) -> some View {
        if RoamApp.isTesting {
            content
        } else {
            content
                .onChange(of: context, initial: true) { _, next in TimeLapseRecorder.shared.follow(next) }
                .onChange(of: scenePhase) { _, phase in TimeLapseRecorder.shared.scenePhaseChanged(to: phase) }
        }
    }
}

// MARK: - Run screen

/// "Record a time-lapse", or the recording itself with its preview and stop button.
struct TimeLapseControl: View {
    var recorder = TimeLapseRecorder.shared
    @State private var explaining = false
    @State private var confirmStop = false

    var body: some View {
        if TimeLapseSources.isAvailable {
            VStack(alignment: .leading, spacing: 8) {
                if let notice = recorder.notice {
                    HStack(alignment: .top) {
                        Text(notice).font(.caption).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 12)
                        Button { recorder.dismissNotice() } label: {
                            Image(systemName: "xmark").font(.caption.bold()).frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Dismiss")
                    }
                    .padding(.leading, 12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
                if recorder.isRecording {
                    // Never push the run's own buttons off a small screen.
                    ViewThatFits(in: .vertical) {
                        card(isCompact: false)
                        card(isCompact: true)
                    }
                } else {
                    startButton
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .onAppear { recorder.setOnScreen(true) }
            .onDisappear { recorder.setOnScreen(false) }
            .sheet(isPresented: $explaining) { TimeLapseIntro(recorder: recorder) }
            .timeLapseStopDialog(isPresented: $confirmStop, recorder: recorder)
        }
    }

    private var startButton: some View {
        Button { explaining = true } label: {
            Label(recorder.canContinue ? "Continue time-lapse" : "Record a time-lapse", systemImage: "timelapse")
                .font(.subheadline.bold()).padding(.horizontal, 14).frame(minHeight: 44)
                .background(.regularMaterial, in: Capsule())
        }
        .disabled(recorder.status == .starting)
    }

    private func card(isCompact: Bool) -> some View {
        HStack(spacing: 12) {
            if let preview = recorder.preview {
                TimeLapsePreview(view: preview)
                    .frame(width: isCompact ? 25 : 54, height: isCompact ? 44 : 96)
                    .clipShape(RoundedRectangle(cornerRadius: isCompact ? 5 : 10))
                    .accessibilityLabel("Camera preview")
            }
            VStack(alignment: .leading, spacing: 2) {
                TimeLapseStatusLabel(status: recorder.status).font(.subheadline.bold())
                if !isCompact {
                    Text("1 frame every \(TimeLapseText.seconds(recorder.interval)) s · no sound")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if recorder.isDemo { TimeLapseDemoLabel() }
            }
            Spacer(minLength: 0)
            Button { recorder.flip() } label: {
                Image(systemName: "arrow.triangle.2.circlepath.camera").font(.body.weight(.semibold)).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Switch camera")
            Button { confirmStop = true } label: {
                Image(systemName: "stop.circle.fill").font(.title.weight(.semibold)).foregroundStyle(.red).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Stop time-lapse")
        }
        .padding(isCompact ? 4 : 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }
}

enum TimeLapseText {
    static func seconds(_ interval: TimeInterval) -> String {
        interval.formatted(.number.precision(.fractionLength(0...1)))
    }
}

private struct TimeLapseStatusLabel: View {
    let status: TimeLapseRecorder.Status

    var body: some View {
        if case .paused(let reason) = status {
            VStack(alignment: .leading, spacing: 1) {
                Label("Paused", systemImage: "pause.circle.fill").accessibilityLabel("Time-lapse paused")
                Text(reason).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        } else {
            Label { Text("Recording") } icon: { Image(systemName: "record.circle").foregroundStyle(.red) }
                .accessibilityLabel("Recording a time-lapse")
        }
    }
}

private struct TimeLapseDemoLabel: View {
    var body: some View {
        Text("Demo picture, not a camera").font(.caption2.bold()).foregroundStyle(Theme.orange)
    }
}

private struct TimeLapsePreview: UIViewRepresentable {
    let view: UIView

    /// Only a container that's really on screen takes the preview. SwiftUI also makes the layout it didn't choose.
    final class Container: UIView {
        var preview: UIView? { didSet { claim() } }
        override func didMoveToWindow() { claim() }

        private func claim() {
            guard window != nil, let preview, preview.superview !== self else { return }
            subviews.forEach { $0.removeFromSuperview() }
            preview.frame = bounds
            preview.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            preview.contentMode = .scaleAspectFill
            addSubview(preview)
        }
    }

    func makeUIView(context: Context) -> Container { Container() }
    func updateUIView(_ container: Container, context: Context) { container.preview = view }
}

private struct TimeLapseSheetIndicator: View {
    var recorder = TimeLapseRecorder.shared
    @State private var confirmStop = false

    var body: some View {
        if recorder.isRecording {
            HStack {
                TimeLapseStatusLabel(status: recorder.status).font(.subheadline.bold())
                Spacer()
                Button("Stop") { confirmStop = true }.buttonStyle(.bordered).accessibilityLabel("Stop time-lapse")
            }
            .padding(.horizontal).padding(.vertical, 8)
            .background(.regularMaterial)
            .timeLapseStopDialog(isPresented: $confirmStop, recorder: recorder)
        }
    }
}

private extension View {
    func timeLapseStopDialog(isPresented: Binding<Bool>, recorder: TimeLapseRecorder) -> some View {
        confirmationDialog("Stop the time-lapse?", isPresented: isPresented, titleVisibility: .visible) {
            Button("Stop and keep it") { recorder.stop() }
            Button("Stop and delete it", role: .destructive) { recorder.stop(deleting: true) }
            Button("Keep recording", role: .cancel) {}
        } message: {
            Text("Your run carries on either way. A kept video is ready when the run ends.")
        }
    }
}

/// What will happen, before iOS asks for the camera.
struct TimeLapseIntro: View {
    @Environment(\.dismiss) private var dismiss
    let recorder: TimeLapseRecorder

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(recorder.canContinue ? "Continue your time-lapse" : "Record a time-lapse").font(.title2.bold())
                if recorder.isDemo { TimeLapseDemoLabel() }
                point("camera", "Roam takes a picture every \(TimeLapseText.seconds(recorder.interval)) seconds while you study and joins them into a short video. It starts with the front camera.")
                point("speaker.slash", "There’s never any sound. The camera is off during breaks and when you leave Roam.")
                point("lock", "The video stays on this iPhone and is never uploaded. Roam deletes it after \(TimeLapsePlan.daysKept) days unless you delete it first, so save the ones you like.")
                point("battery.75percent", "The camera uses extra battery. Plug in for a long session, and stand your iPhone upright.")
                Button(recorder.canContinue ? "Continue recording" : "Start recording") {
                    dismiss()
                    Task { await recorder.start() }
                }
                .buttonStyle(.primaryAction)
                Button("Not now") { dismiss() }.frame(maxWidth: .infinity, minHeight: 44)
            }
            .padding(24)
        }
        .presentationDetents([.medium, .large])
    }

    private func point(_ symbol: String, _ text: String) -> some View {
        Label { Text(text).font(.subheadline) } icon: { Image(systemName: symbol).foregroundStyle(Theme.orange).frame(width: 28) }
    }
}

// MARK: - Summary

struct TimeLapseSummary: View {
    let record: RunRecord
    var recorder = TimeLapseRecorder.shared

    var body: some View {
        switch recorder.result(for: record) {
        case .none: EmptyView()
        case .preparing: panel { ProgressView("Preparing your time-lapse…") }
        case .tooShort:
            panel { Text("Your time-lapse was too short to make a video, so nothing was kept.").font(.subheadline).foregroundStyle(.secondary) }
        case .failed:
            panel {
                Text("Couldn’t finish your time-lapse. The recording is still on this iPhone.").font(.subheadline)
                HStack(spacing: 12) {
                    Button("Try again") { recorder.retry(record) }
                    Button("Delete", role: .destructive) { recorder.delete(record) }
                }
                .buttonStyle(.bordered)
            }
        case .ready(let url, let date, let isDemo):
            panel { TimeLapseVideo(url: url, deletedOn: date, isDemo: isDemo) { recorder.delete(record) } }
        }
    }

    private func panel(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 12) { content() }
            .multilineTextAlignment(.center)
            .padding().frame(maxWidth: .infinity)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct TimeLapseVideo: View {
    let url: URL
    let deletedOn: Date
    let isDemo: Bool
    let onDelete: () -> Void
    @State private var player: AVPlayer?
    @State private var saving = TimeLapsePhotos.Progress.idle
    @State private var confirmDelete = false

    var body: some View {
        Label("Your time-lapse", systemImage: "timelapse").font(.headline)
        if isDemo { TimeLapseDemoLabel() }
        TimeLapsePlayer(player: player)
            .frame(width: 360 * 9 / 16, height: 360)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .onAppear {
                TimeLapseAudio.begin()
                let player = AVPlayer(url: url)
                player.isMuted = true
                self.player = player
            }
            .onDisappear {
                player?.pause()
                player = nil
                TimeLapseAudio.end()
            }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { actions }
            VStack(spacing: 12) { actions }
        }
        .controlSize(.large)
        if saving == .denied {
            Text("Roam can’t add to Photos. You can allow it under Roam in the Settings app, or use Share.").font(.caption)
        } else if saving == .failed {
            Text("Couldn’t save to Photos. Try again, or use Share.").font(.caption)
        }
        Text("Only on this iPhone and not backed up. Roam deletes it on \(deletedOn.formatted(date: .abbreviated, time: .omitted)).")
            .font(.caption).foregroundStyle(.secondary)
        Button("Delete time-lapse", role: .destructive) { confirmDelete = true }
            .frame(minHeight: 44)
            .confirmationDialog("Delete this time-lapse?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    player = nil
                    onDelete()
                }
            } message: {
                Text("Your study session stays. A copy you saved or shared isn’t affected.")
            }
    }

    @ViewBuilder private var actions: some View {
        ShareLink(item: url, preview: SharePreview("My Roam study time-lapse")) {
            Label("Share", systemImage: "square.and.arrow.up").fixedSize().frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        Button {
            saving = .working
            Task { saving = await TimeLapsePhotos.save(url) }
        } label: {
            Label(saving == .saved ? "Saved" : "Save to Photos", systemImage: saving == .saved ? "checkmark" : "square.and.arrow.down")
                .fixedSize().frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .disabled(saving == .working || saving == .saved)
    }
}

/// The system player, kept away from the Lock Screen's music controls. `VideoPlayer` has no setting for that.
private struct TimeLapsePlayer: UIViewControllerRepresentable {
    let player: AVPlayer?

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.updatesNowPlayingInfoCenter = false
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
    }
}

/// Lets music keep playing while a silent video is on screen, then puts Roam's audio setting back.
@MainActor
enum TimeLapseAudio {
    private static var viewers = 0
    private static var previous: (category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions)?

    static func begin() {
        viewers += 1
        guard viewers == 1 else { return }
        let session = AVAudioSession.sharedInstance()
        previous = (session.category, session.mode, session.categoryOptions)
        try? session.setCategory(.ambient, mode: .default)
    }

    static func end() {
        viewers -= 1
        guard viewers == 0, let last = previous else { return }
        previous = nil
        try? AVAudioSession.sharedInstance().setCategory(last.category, mode: last.mode, options: last.options)
    }
}

/// Adds to Photos without ever being able to read it.
enum TimeLapsePhotos {
    enum Progress { case idle, working, saved, denied, failed }

    nonisolated static func save(_ url: URL) async -> Progress {
        guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else { return .denied }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
            }
            return .saved
        } catch {
            Diagnostics.record(.timeLapse, .storage)
            return .failed
        }
    }
}
