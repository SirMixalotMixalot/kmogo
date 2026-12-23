import SwiftUI
import XCTest
@testable import Roam

@MainActor
final class RunGoalTests: XCTestCase {
    private let secret = "Finish calculus problem set 4"
    private func store() async -> AppStore {
        let store = AppStore(fileURL: nil, routeProvider: { a, b in RouteResult(path: [a, b], km: 100, mode: .foot) },
                             placeNamer: { _ in nil }, notificationsEnabled: false)
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        await store.setDestination(Cities.city(id: "toronto")!)
        return store
    }

    func testAGoalCanBeAddedChangedAndRemovedMidRun() async throws {
        let store = await store()
        store.startRun(km: 5)
        let run = try XCTUnwrap(store.state.activeRun)
        store.setActiveStudyGoal(nil, for: run.id) // Skipped the prompt.
        store.setActiveStudyGoal(secret, for: run.id)
        XCTAssertEqual(store.state.activeRun?.studyGoal, secret)
        XCTAssertEqual(store.state.activeRun?.realEndDate, run.realEndDate)
        store.setActiveStudyGoal(nil, for: run.id)
        XCTAssertNil(store.state.activeRun?.studyGoal)
    }

    func testTheGoalNeverReachesTheLiveActivity() async throws {
        let store = await store()
        store.startRun(km: 5, studyGoal: secret)
        let run = try XCTUnwrap(store.state.activeRun)
        let shown = RunActivityPresentation(run: run, destination: "Toronto", strict: true)
        XCTAssertFalse(String(describing: shown).contains("calculus"))
        store.finishRun(completed: false)
        XCTAssertFalse(String(describing: store.runActivityCompletion).contains("calculus"))
    }

    func testGoalRendering() async throws {
        let store = await store()
        for look in SnapshotLook.allCases {
            try await snapshot("goal-row", look, size: CGSize(width: 393, height: 500)) {
                VStack(spacing: 20) {
                    RunGoalRow(goal: nil) {}
                    RunGoalRow(goal: secret) {}
                }.padding(30).tint(Theme.orange)
            }
            try await snapshot("goal-editor", look) {
                RunGoalEditor(runID: UUID(), goal: secret).tint(Theme.orange).environment(store)
            }
        }
    }
}
