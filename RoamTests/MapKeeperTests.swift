import MapKit
import SwiftUI
import XCTest
@testable import Roam

/// MapKit crashed the app when a map went away just after it appeared, which failed build 44.
@MainActor
final class MapKeeperTests: XCTestCase {
    private var store: AppStore!

    override func setUp() async throws {
        store = AppStore(fileURL: nil, routeProvider: { a, b in RouteResult(path: [a, b], km: 554, mode: .foot) },
                         placeNamer: { _ in nil }, notificationsEnabled: false)
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        await store.setDestination(Cities.city(id: "montreal")!)
    }

    func testTheTimerScreensMapOutlivesIt() async throws {
        store.startRun(km: 5)
        let run = try XCTUnwrap(store.state.activeRun)
        try await check { ActiveRunView(run: run) }
    }

    func testTheStudyTabsMapOutlivesIt() async throws { try await check { StudyView() } }
    func testTheJourneyTabsMapOutlivesIt() async throws { try await check { JourneyView() } }

    /// Shows a screen, takes it away, and checks its map stays for a moment and is then let go.
    private func check(_ screen: () -> some View) async throws {
        weak var map: MKMapView?
        try await show(screen()) { map = $0 }
        // MapKit's timer runs 0.1 s after a map appears. Main queue delays run in order, even on a
        // slow machine, so this always looks before the map is let go.
        await withCheckedContinuation { done in DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { done.resume() } }
        XCTAssertNotNil(map, "The map went away with its screen, so MapKit's timer can crash the app")
        try await eventually("the map is let go") { map == nil }
    }

    private func show(_ screen: some View, found: (MKMapView) -> Void) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = UIHostingController(rootView: screen.environment(store).environment(AccountStore()).environment(GroupRunStore()))
        window.makeKeyAndVisible()
        try await eventually("the map is showing") { Self.map(in: window) != nil }
        try await Task.sleep(for: .milliseconds(50))
        autoreleasepool {
            Self.map(in: window).map(found)
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    private static func map(in view: UIView) -> MKMapView? {
        if let map = view as? MKMapView { return map }
        for child in view.subviews { if let map = map(in: child) { return map } }
        return nil
    }
}
