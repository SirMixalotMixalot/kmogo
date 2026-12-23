@preconcurrency import AVFoundation
import UIKit

/// Why frames aren't coming, other than a break or leaving Roam.
enum TimeLapseInterruption: Equatable {
    case inUse, tooHot, unavailable

    var message: String {
        switch self {
        case .inUse: "Another app or a call is using the camera"
        case .tooHot: "Your iPhone needs to cool down"
        case .unavailable: "The camera isn’t available"
        }
    }
}

/// Something that can show itself and hand over one frame when asked.
@MainActor
protocol TimeLapseSource: AnyObject {
    var preview: UIView { get }
    /// Called with nil once frames can be taken again.
    var onInterruption: ((TimeLapseInterruption?) -> Void)? { get set }
    func setRunning(_ running: Bool)
    func flip()
    /// The next frame, or nil if none arrives in time.
    func frame(within seconds: TimeInterval) async -> TimeLapseFrame?
}

/// How far a camera's picture must be turned to be upright on a phone standing in portrait. Some
/// front cameras are mounted a quarter turn from the usual, so this comes from the device.
enum TimeLapseAngle {
    static let usual: CGFloat = 90

    /// Before iOS 27 the system only gives angles for how the phone is held right now. Turning the phone
    /// moves the two cameras' angles in opposite directions, so together they cancel that out. The back
    /// camera needs the usual angle on every iPhone. Any other answer means the phone's position hasn't been
    /// read yet, and using it would record upside down.
    static func portrait(front: CGFloat, back: CGFloat) -> CGFloat {
        let angle = (front + back - usual + 720).truncatingRemainder(dividingBy: 360)
        return angle == 0 ? 0 : usual
    }

    /// Clockwise turn for a frame that still arrives wider than tall: undo a wrong quarter turn, or make a missing one.
    static func correction(for frame: TimeLapseFrame) -> CGFloat {
        guard CVPixelBufferGetWidth(frame.buffer) > CVPixelBufferGetHeight(frame.buffer) else { return 0 }
        return frame.angle.truncatingRemainder(dividingBy: 180) == 0 ? usual : -frame.angle
    }
}

/// Waits a little longer before each try, then gives up until the camera works or is switched on again.
struct TimeLapseRetry {
    static let delays: [TimeInterval] = [1, 2, 4]
    private var tries = 0

    mutating func next() -> TimeInterval? {
        guard tries < Self.delays.count else { return nil }
        defer { tries += 1 }
        return Self.delays[tries]
    }

    mutating func reset() { tries = 0 }
}

enum TimeLapseSources {
    /// A drawn scene stands in for the camera, only in debug builds in the simulator.
    #if DEBUG && targetEnvironment(simulator)
    static let isDemo = true
    static let isAvailable = true
    @MainActor static func make() -> any TimeLapseSource { TimeLapseDemoSource() }
    static func authorize() async -> Bool { true }
    #else
    static let isDemo = false
    static let isAvailable = TimeLapseCamera.device(.front) != nil || TimeLapseCamera.device(.back) != nil
    @MainActor static func make() -> any TimeLapseSource { TimeLapseCamera() }
    static func authorize() async -> Bool { await AVCaptureDevice.requestAccess(for: .video) }
    #endif
}

/// The front or back camera. It has no microphone input, so it can't record sound or interrupt music.
@MainActor
final class TimeLapseCamera: TimeLapseSource {
    /// Enough for a usable preview, and far less work for the phone than the usual 30.
    private nonisolated static let framesPerSecond = 10.0

    var onInterruption: ((TimeLapseInterruption?) -> Void)?
    let preview: UIView
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let grabber = TimeLapseGrabber()
    private let queue = DispatchQueue(label: "com.roamstudy.Roam.time-lapse")
    private var position = AVCaptureDevice.Position.front
    private var isRunning = false
    private var retry = TimeLapseRetry()
    private var restarting: Task<Void, Never>?
    private var rotations: [AVCaptureDevice.Position: AVCaptureDevice.RotationCoordinator] = [:]
    private var observers: [NSObjectProtocol] = []

    nonisolated static func device(_ position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        .default(.builtInWideAngleCamera, for: .video, position: position)
    }

    private final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    }

    init() {
        let view = PreviewView()
        preview = view
        if let layer = view.layer as? AVCaptureVideoPreviewLayer {
            layer.session = session
            layer.videoGravity = .resizeAspectFill
        }
        if Self.device(.front) == nil { position = .back }
        session.automaticallyConfiguresApplicationAudioSession = false
        for position in [AVCaptureDevice.Position.front, .back] {
            rotations[position] = Self.device(position).map { .init(device: $0, previewLayer: nil) }
        }
        configure()
        observe()
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        let session = session
        queue.async { session.stopRunning() }
    }

    func setRunning(_ running: Bool) {
        guard running != isRunning else { return }
        isRunning = running
        retry.reset()
        restarting?.cancel()
        if running {
            grabber.waitForExposure()
            setAngle()
        } else {
            grabber.cancel()
        }
        let session = session
        queue.async { running ? session.startRunning() : session.stopRunning() }
        guard running else { return }
        Task { [weak self] in
            // Before iOS 27 the angles come from motion, which may not have been read yet.
            try? await Task.sleep(for: .seconds(1))
            if let self, isRunning { setAngle() }
        }
    }

    private var angle: CGFloat {
        guard let rotation = rotations[position] else { return TimeLapseAngle.usual }
        #if compiler(>=6.4)
        if #available(iOS 27, *) { return rotation.videoRotationAngleRelative(toDeviceOrientation: .portrait) }
        #endif
        guard position == .front, let back = rotations[.back] else { return TimeLapseAngle.usual }
        return TimeLapseAngle.portrait(front: rotation.videoRotationAngleForHorizonLevelCapture,
                                       back: back.videoRotationAngleForHorizonLevelCapture)
    }

    private func setAngle() {
        let angle = angle, output = output, grabber = grabber
        queue.async { [weak self] in
            if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(angle) {
                if connection.videoRotationAngle != angle { connection.videoRotationAngle = angle }
                grabber.setAngle(angle)
            }
            Task { @MainActor in self?.turnPreview(to: angle) }
        }
    }

    private func turnPreview(to angle: CGFloat) {
        guard let connection = (preview.layer as? AVCaptureVideoPreviewLayer)?.connection,
              connection.isVideoRotationAngleSupported(angle) else { return }
        connection.videoRotationAngle = angle
    }

    func flip() {
        let other: AVCaptureDevice.Position = position == .front ? .back : .front
        guard Self.device(other) != nil else { return }
        position = other
        grabber.waitForExposure()
        configure()
    }

    func frame(within seconds: TimeInterval) async -> TimeLapseFrame? {
        let frame = await grabber.next(within: seconds)
        if frame != nil { retry.reset() }
        return frame
    }

    private func configure() {
        let position = position, session = session, output = output, grabber = grabber, queue = queue
        queue.async {
            session.beginConfiguration()
            session.inputs.forEach(session.removeInput)
            guard let device = Self.device(position), let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input) else { return session.commitConfiguration() }
            session.sessionPreset = .high
            session.addInput(input)
            if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
            if session.outputs.isEmpty, session.canAddOutput(output) {
                output.alwaysDiscardsLateVideoFrames = true
                output.setSampleBufferDelegate(grabber, queue: queue)
                session.addOutput(output)
            }
            if let connection = output.connection(with: .video) {
                // Never mirrored, so notes stay readable.
                if connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = false
                }
            }
            session.commitConfiguration()
            if (try? device.lockForConfiguration()) != nil {
                let ranges = device.activeFormat.videoSupportedFrameRateRanges
                if ranges.contains(where: { $0.minFrameRate <= Self.framesPerSecond && $0.maxFrameRate >= Self.framesPerSecond }) {
                    let duration = CMTime(value: 1, timescale: CMTimeScale(Self.framesPerSecond))
                    device.activeVideoMinFrameDuration = duration
                    device.activeVideoMaxFrameDuration = duration
                }
                device.unlockForConfiguration()
            }
        }
        setAngle()
    }

    private func observe() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: .main) { [weak self] note in
                let code = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int
                let reason = code.flatMap(AVCaptureSession.InterruptionReason.init)
                MainActor.assumeIsolated { self?.interrupted(by: reason) }
            },
            center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.interruptionEnded() }
            },
            // For example when iOS restarts its media services. The session has stopped by then.
            center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.restart() }
            }
        ]
    }

    private func interrupted(by reason: AVCaptureSession.InterruptionReason?) {
        switch reason {
        case .videoDeviceNotAvailableInBackground: break // Leaving Roam is already handled.
        case .videoDeviceInUseByAnotherClient, .videoDeviceNotAvailableWithMultipleForegroundApps: onInterruption?(.inUse)
        case .videoDeviceNotAvailableDueToSystemPressure: onInterruption?(.tooHot)
        default: onInterruption?(.unavailable)
        }
    }

    private func interruptionEnded() {
        grabber.waitForExposure()
        onInterruption?(nil)
    }

    private func restart() {
        guard isRunning else { return }
        restarting?.cancel()
        guard let delay = retry.next() else {
            onInterruption?(.unavailable)
            return
        }
        restarting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, isRunning else { return }
            grabber.waitForExposure()
            let session = session
            queue.async { if !session.isRunning { session.startRunning() } }
        }
    }
}

/// Lets every camera frame go except the one being waited for.
private final class TimeLapseGrabber: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: CheckedContinuation<TimeLapseFrame?, Never>?
    private var request = 0
    private var skipping = 0
    private var angle = TimeLapseAngle.usual

    /// The first frames after starting are dark while the exposure settles.
    func waitForExposure() { lock.withLock { skipping = 8 } }

    func setAngle(_ angle: CGFloat) { lock.withLock { self.angle = angle } }

    func next(within seconds: TimeInterval) async -> TimeLapseFrame? {
        await withCheckedContinuation { continuation in
            let id = lock.withLock {
                waiting?.resume(returning: nil)
                waiting = continuation
                request += 1
                return request
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [self] in
                resume(nil) { self.request == id }
            }
        }
    }

    func cancel() { resume(nil) { true } }

    private func resume(_ frame: TimeLapseFrame?, if condition: () -> Bool) {
        let continuation = lock.withLock {
            guard condition() else { return nil as CheckedContinuation<TimeLapseFrame?, Never>? }
            defer { waiting = nil }
            return waiting
        }
        continuation?.resume(returning: frame)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        resume(TimeLapseFrame(buffer: buffer, angle: lock.withLock { angle })) {
            if skipping > 0 { skipping -= 1; return false }
            return true
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
/// A drawn desk with a studying runner, clearly marked, so the flow can be tried without a camera.
@MainActor
final class TimeLapseDemoSource: TimeLapseSource {
    var onInterruption: ((TimeLapseInterruption?) -> Void)?
    let preview: UIView = UIImageView()
    private var isFront = true
    private var count = 0

    func setRunning(_ running: Bool) { if running { showPreview() } }

    func flip() {
        isFront.toggle()
        showPreview()
    }

    func frame(within seconds: TimeInterval) async -> TimeLapseFrame? {
        count += 1
        showPreview()
        return Self.buffer(size: CGSize(width: 1080, height: 1920)) { draw(in: $0) }.map { TimeLapseFrame(buffer: $0) }
    }

    private func showPreview() {
        let size = CGSize(width: 180, height: 320)
        (preview as? UIImageView)?.image = UIGraphicsImageRenderer(size: size).image { _ in draw(in: size) }
    }

    static func buffer(size: CGSize, draw: (CGSize) -> Void) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height),
                                      bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(context)
        draw(size)
        UIGraphicsPopContext()
        return buffer
    }

    /// Daylight fades, the head nods and the pile of finished pages grows, so changes are easy to see.
    private func draw(in size: CGSize) {
        let w = size.width, h = size.height, t = Double(count)
        func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ color: UIColor, round: Double = 0) {
            color.setFill()
            UIBezierPath(roundedRect: CGRect(x: w * x, y: h * y, width: w * width, height: h * height), cornerRadius: w * round).fill()
        }
        let night = min(1, t / 300)
        box(0, 0, 1, 1, isFront ? UIColor(red: 0.86 - 0.5 * night, green: 0.82 - 0.5 * night, blue: 0.76 - 0.36 * night, alpha: 1)
                                : UIColor(red: 0.30, green: 0.42, blue: 0.46, alpha: 1))
        box(0.58, 0.12, 0.32, 0.22, UIColor(red: 0.45 - 0.35 * night, green: 0.72 - 0.6 * night, blue: 0.95 - 0.7 * night, alpha: 1), round: 0.02)
        let nod = sin(t / 3) * 0.012, sway = sin(t / 7) * 0.02
        box(0.27 + sway, 0.50, 0.46, 0.30, Theme.uiOrange, round: 0.12)
        box(0.36 + sway, 0.34 + nod, 0.28, 0.18, UIColor(red: 0.88, green: 0.68, blue: 0.54, alpha: 1), round: 0.14)
        box(0.35 + sway, 0.32 + nod, 0.30, 0.07, UIColor(red: 0.20, green: 0.13, blue: 0.10, alpha: 1), round: 0.08)
        box(0, 0.74, 1, 0.26, UIColor(red: 0.45, green: 0.30, blue: 0.20, alpha: 1))
        box(0.28, 0.64, 0.44, 0.13, UIColor(white: 0.75, alpha: 1), round: 0.02)
        for page in 0..<min(12, count / 15 + 1) { box(0.04, 0.80 - Double(page) * 0.006, 0.20, 0.005, .white) }
        let text = "DEMO · NOT A CAMERA" as NSString
        text.draw(at: CGPoint(x: w * 0.06, y: h * 0.05), withAttributes: [
            .font: UIFont.systemFont(ofSize: w * 0.06, weight: .heavy), .foregroundColor: UIColor.white,
            .backgroundColor: UIColor.black.withAlphaComponent(0.7)])
    }
}
#endif
