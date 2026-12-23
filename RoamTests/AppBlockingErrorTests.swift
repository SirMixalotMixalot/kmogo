import SwiftUI
import XCTest
@testable import Roam

@MainActor
final class AppBlockingErrorTests: XCTestCase {
    private var window: UIWindow?

    override func tearDown() async throws {
        AppBlocker.shared.errorMessage = nil
        window?.isHidden = true
        window = nil
    }

    /// An alert on the screen behind the run would close the run to show itself.
    func testAnErrorDuringARunLeavesTheRunOpen() async throws {
        let store = AppStore(fileURL: nil, notificationsEnabled: false)
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        let host = try show(store)
        store.startExplore(route: [Cities.waterloo.coordinate, Cities.all[1].coordinate], km: 5)
        store.goalPromptRunID = nil
        try await Task.sleep(for: .seconds(2))
        let run = try XCTUnwrap(host.presentedViewController)

        AppBlocker.shared.errorMessage = "Test"
        try await Task.sleep(for: .milliseconds(1500))
        XCTAssertTrue(host.presentedViewController === run)
        XCTAssertEqual((run.presentedViewController as? UIAlertController)?.title, "App blocking")
    }

    func testAnErrorAtTheStartWaitsForTheGoalQuestion() async throws {
        let store = AppStore(fileURL: nil, notificationsEnabled: false)
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        let host = try show(store)
        store.startExplore(route: [Cities.waterloo.coordinate, Cities.all[1].coordinate], km: 5)
        store.goalPromptRunID = store.state.activeRun?.id
        AppBlocker.shared.errorMessage = "Test"
        try await Task.sleep(for: .seconds(3))
        let run = try XCTUnwrap(host.presentedViewController)
        XCTAssertNotNil(run.presentedViewController)
        XCTAssertFalse(run.presentedViewController is UIAlertController)

        store.goalPromptRunID = nil
        try await Task.sleep(for: .seconds(2))
        XCTAssertTrue(host.presentedViewController === run)
        XCTAssertEqual((run.presentedViewController as? UIAlertController)?.title, "App blocking")
    }

    func testAnErrorWithNoRunStillShows() async throws {
        let store = AppStore(fileURL: nil, notificationsEnabled: false)
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        store.publicUsername = "runner"
        let host = try show(store)
        try await Task.sleep(for: .seconds(1))
        AppBlocker.shared.errorMessage = "Test"
        try await Task.sleep(for: .milliseconds(1500))
        XCTAssertEqual((host.presentedViewController as? UIAlertController)?.title, "App blocking")
    }

    private func show(_ store: AppStore) throws -> UIViewController {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: RootView()
            .environment(store).environment(AccountStore()).environment(GroupRunStore()))
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window
        return host
    }
}
