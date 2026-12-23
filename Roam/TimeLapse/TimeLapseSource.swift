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
    func frame() async -> TimeLapseFrame?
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
        if running { grabber.waitForExposure() } else { grabber.cancel() }
        let session = session
        queue.async { running ? session.startRunning() : session.stopRunning() }
    }

    func flip() {
        let other: AVCaptureDevice.Position = position == .front ? .back : .front
        guard Self.device(other) != nil else { return }
        position = other
        grabber.waitForExposure()
        configure()
    }

    func frame() async -> TimeLapseFrame? { await grabber.next() }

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
                // Upright for a phone standing in portrait, and never mirrored, so notes stay readable.
                if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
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
        grabber.waitForExposure()
        let session = session
        queue.async { if !session.isRunning { session.startRunning() } }
    }
}

/// Lets every camera frame go except the one being waited for.
private final class TimeLapseGrabber: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: CheckedContinuation<TimeLapseFrame?, Never>?
    private var request = 0
    private var skipping = 0

    /// The first frames after starting are dark while the exposure settles.
    func waitForExposure() { lock.withLock { skipping = 8 } }

    /// The next frame, or nil if none arrives within three seconds.
    func next() async -> TimeLapseFrame? {
        await withCheckedContinuation { continuation in
            let id = lock.withLock {
                waiting?.resume(returning: nil)
                waiting = continuation
                request += 1
                return request
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [self] in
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
        resume(TimeLapseFrame(buffer: buffer)) {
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

    func frame() async -> TimeLapseFrame? {
        count += 1
        showPreview()
        return Self.buffer(size: CGSize(width: 1080, height: 1920)) { draw(in: $0) }.map(TimeLapseFrame.init)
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
