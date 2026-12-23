import SwiftUI
import XCTest
@testable import Roam

/// iOS 26 hides the cancel button of a confirmation dialog, so these must be alerts with both choices.
@MainActor
final class ConfirmationTests: XCTestCase {
    private func store() async -> AppStore {
        let store = AppStore(fileURL: nil, routeProvider: { a, b in RouteResult(path: [a, b], km: 100, mode: .foot) },
                             placeNamer: { _ in nil }, notificationsEnabled: false)
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        await store.setDestination(Cities.city(id: "toronto")!)
        return store
    }

    /// Titles of the alert a view shows as soon as it appears.
    private func choices(_ view: some View) async throws -> [String?] {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: view)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        for _ in 0..<200 {
            var shown: UIViewController? = host
            while let current = shown {
                if let alert = current as? UIAlertController {
                    XCTAssertEqual(alert.preferredStyle, .alert)
                    return alert.actions.map(\.title)
                }
                shown = current.presentedViewController
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        return []
    }

    func testEndingARunOffersToKeepGoing() async throws {
        let store = await store()
        store.startRun(km: 5)
        let view = ActiveRunView(run: try XCTUnwrap(store.state.activeRun), confirmEnd: true)
        let titles = try await choices(view.environment(store).environment(GroupRunStore()))
        XCTAssertEqual(Set(titles), ["End session", "Keep studying"])
    }

    func testResettingOffersToCancel() async throws {
        let view = SettingsView(confirmReset: true)
        let titles = try await choices(view.environment(await store()).environment(AccountStore()))
        XCTAssertEqual(Set(titles), ["Reset", "Cancel"])
    }
}
