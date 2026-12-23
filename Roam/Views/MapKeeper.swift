import MapKit
import SwiftUI

extension View {
    /// Use on every `Map`. MapKit starts a timer as a map appears, and crashes the app if the map
    /// is gone when it fires (`-[MKMapViewInternal startEffects]`). This keeps the map in memory
    /// for a second after its screen goes away, so the timer always finds it.
    func keepsMapUntilSettled() -> some View { background(MapKeeper().accessibilityHidden(true)) }
}

private struct MapKeeper: UIViewRepresentable {
    func makeUIView(context: Context) -> MapKeeperView {
        let view = MapKeeperView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: MapKeeperView, context: Context) { view.findMap() }
}

private final class MapKeeperView: UIView {
    private let kept = KeptMap()

    override func didMoveToWindow() {
        super.didMoveToWindow()
        findMap()
        // The map can join the screen just after this view does.
        DispatchQueue.main.async { [weak self] in self?.findMap() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        findMap()
    }

    func findMap() {
        guard window != nil, kept.map?.window == nil else { return }
        var ancestor = superview
        while let view = ancestor {
            if let map = Self.map(in: view) { return kept.map = map }
            ancestor = view.superview
        }
    }

    private static func map(in view: UIView) -> MKMapView? {
        if let map = view as? MKMapView { return map }
        for child in view.subviews { if let map = map(in: child) { return map } }
        return nil
    }

    deinit {
        let kept = kept
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { kept.map = nil }
    }
}

/// Only used on the main thread. It lets the map outlive the view that found it.
private final class KeptMap: @unchecked Sendable {
    var map: MKMapView?
}
