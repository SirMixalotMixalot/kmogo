import MapKit
import SwiftUI

/// Keep one native viewer alive while the map and timer redraw every second.
struct StableLookAroundPreview: UIViewControllerRepresentable {
    let scene: MKLookAroundScene

    func makeUIViewController(context: Context) -> MKLookAroundViewController {
        let controller = MKLookAroundViewController(scene: scene)
        controller.isNavigationEnabled = false
        controller.showsRoadLabels = false
        controller.pointOfInterestFilter = .excludingAll
        controller.badgePosition = .bottomTrailing
        return controller
    }

    func updateUIViewController(_ controller: MKLookAroundViewController, context: Context) {
        if controller.scene !== scene { controller.scene = scene }
    }
}
