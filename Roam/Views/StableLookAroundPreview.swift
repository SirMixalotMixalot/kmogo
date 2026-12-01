import MapKit
import SwiftUI
import UIKit

/// Pre-render the next street before changing what the inset displays.
struct StableLookAroundPreview: View {
    let scene: MKLookAroundScene
    @State private var frames = StreetViewFrameStore<UIImage>()

    var body: some View {
        GeometryReader { geometry in
            let loading = frames.isLoading || !frames.hasAttemptedLoad
            let key = RenderKey(scene: ObjectIdentifier(scene),
                                width: max(1, Int(geometry.size.width.rounded(.up))),
                                height: max(1, Int(geometry.size.height.rounded(.up))))
            Group {
                if let frame = frames.frame {
                    StreetViewImage(image: frame)
                } else {
                    VStack(spacing: 6) {
                        if loading { ProgressView() }
                        Text(loading ? "Loading Street View…" : "Street View isn’t available here.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .background(.regularMaterial)
            .task(id: key) {
                guard geometry.size.width > 0, geometry.size.height > 0 else { return }
                let request = StreetViewImageRequest(scene: scene,
                    size: CGSize(width: CGFloat(key.width), height: CGFloat(key.height)))
                await frames.load { try await request.image() }
            }
        }
        .onDisappear { frames.cancel() }
        .accessibilityLabel("Street View preview")
    }

    private struct RenderKey: Hashable {
        var scene: ObjectIdentifier
        var width: Int
        var height: Int
    }
}

@MainActor
private final class StreetViewImageRequest {
    private let snapshotter: MKLookAroundSnapshotter

    init(scene: MKLookAroundScene, size: CGSize) {
        let options = MKLookAroundSnapshotter.Options()
        options.size = size
        options.pointOfInterestFilter = .excludingAll
        snapshotter = MKLookAroundSnapshotter(scene: scene, options: options)
    }

    func image() async throws -> UIImage {
        try await withTaskCancellationHandler {
            let snapshot = try await snapshotter.snapshot
            try Task.checkCancellation()
            return snapshot.image
        } onCancel: {
            Task { @MainActor [self] in snapshotter.cancel() }
        }
    }
}

private struct StreetViewImage: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView(image: image)
        // Keep the complete MapKit image, including its attribution, visible.
        view.contentMode = .scaleAspectFit
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }

    func updateUIView(_ view: UIImageView, context: Context) {
        guard view.image !== image else { return }
        if UIAccessibility.isReduceMotionEnabled {
            view.image = image
        } else {
            UIView.transition(with: view, duration: 0.25,
                              options: [.transitionCrossDissolve, .beginFromCurrentState, .allowAnimatedContent]) {
                view.image = image
            }
        }
    }
}
