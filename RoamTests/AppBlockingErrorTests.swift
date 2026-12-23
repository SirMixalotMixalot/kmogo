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
        try await eventually("the run opens") { host.presentedViewController?.isBeingPresented == false }
        let run = try XCTUnwrap(host.presentedViewController)

        AppBlocker.shared.errorMessage = "Test"
        try await eventually("the error shows over the run") { alertTitle(over: run) == "App blocking" }
        XCTAssertTrue(host.presentedViewController === run)
    }

    func testAnErrorAtTheStartWaitsForTheGoalQuestion() async throws {
        let store = AppStore(fileURL: nil, notificationsEnabled: false)
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        let host = try show(store)
        store.startExplore(route: [Cities.waterloo.coordinate, Cities.all[1].coordinate], km: 5)
        store.goalPromptRunID = store.state.activeRun?.id
        AppBlocker.shared.errorMessage = "Test"
        try await eventually("the goal question shows") {
            host.presentedViewController?.presentedViewController?.isBeingPresented == false
        }
        let run = try XCTUnwrap(host.presentedViewController)
        XCTAssertFalse(run.presentedViewController is UIAlertController)
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(run.presentedViewController is UIAlertController, "The error waits its turn")

        store.goalPromptRunID = nil
        try await eventually("the error shows after the goal question") { alertTitle(over: run) == "App blocking" }
        XCTAssertTrue(host.presentedViewController === run)
    }

    func testAnErrorWithNoRunStillShows() async throws {
        let store = AppStore(fileURL: nil, notificationsEnabled: false)
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        store.publicUsername = "runner"
        let host = try show(store)
        try await Task.sleep(for: .seconds(1))
        AppBlocker.shared.errorMessage = "Test"
        try await eventually("the error shows") { alertTitle(over: host) == "App blocking" }
    }

    private func alertTitle(over screen: UIViewController) -> String? {
        (screen.presentedViewController as? UIAlertController)?.title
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
