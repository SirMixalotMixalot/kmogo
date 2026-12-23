import MapKit
import SwiftUI

/// The scene being browsed, so the sheet can never open without one.
struct BrowsingScene: Identifiable {
    let id = UUID()
    let scene: MKLookAroundScene
}

/// An intentional browsing surface, separate from the automatically updating inset.
struct InteractiveStreetView: View {
    @Environment(\.dismiss) private var dismiss
    let scene: MKLookAroundScene

    var body: some View {
        NavigationStack {
            StreetViewController(scene: scene)
                .safeAreaInset(edge: .bottom) {
                    Text("Drag to look around. Your timer keeps going, and you stay where you are on your route.")
                        .font(.callout).foregroundStyle(.secondary)
                        .padding().frame(maxWidth: .infinity).background(Theme.card)
                }
                .navigationTitle("Look around")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Back to session") { dismiss() } } }
        }
    }
}

private struct StreetViewController: UIViewControllerRepresentable {
    let scene: MKLookAroundScene

    func makeUIViewController(context: Context) -> MKLookAroundViewController {
        let controller = MKLookAroundViewController(scene: scene)
        controller.isNavigationEnabled = true
        controller.showsRoadLabels = true
        return controller
    }

    func updateUIViewController(_ controller: MKLookAroundViewController, context: Context) {
        // Do not replace its scene during a live heartbeat: the user owns this camera.
    }
}
