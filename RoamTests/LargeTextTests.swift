import SwiftUI
import XCTest
@testable import Roam

/// Pictures of the screens that broke at accessibility text sizes.
@MainActor
final class LargeTextTests: XCTestCase {
    private lazy var now = Date()
    private var store: AppStore!

    override func setUp() async throws {
        store = AppStore(fileURL: nil, routeProvider: { a, b in RouteResult(path: [a, b], km: 554, mode: .foot) },
                         placeNamer: { _ in nil }, notificationsEnabled: false)
        store.clock = { [unowned self] in now }
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        await store.setDestination(Cities.city(id: "montreal")!)
        now -= 12 * 3600
        store.startRun(km: 116.2)
        now += 116.2 * 360
        store.tick()
        store.finishedRunID = nil
    }

    private func dress(_ view: some View) -> some View {
        view.tint(Theme.accent).environment(store).environment(AccountStore()).environment(GroupRunStore())
    }

    func testRunScreenRendering() async throws {
        now = Date().addingTimeInterval(-620)
        store.startRun(km: 5, studyGoal: "Finish calculus problem set 4")
        now = Date()
        for look in SnapshotLook.allCases {
            try await snapshot("run", look, wait: 1.5) { dress(ActiveRunView(run: store.state.activeRun!)) }
        }
        store.pauseRun()
        for look in SnapshotLook.allCases {
            try await snapshot("break", look, wait: 1.5) { dress(ActiveRunView(run: store.state.activeRun!)) }
        }
    }

    func testRunScreenWithoutAGoalAndWithCheatsRendering() async throws {
        now = Date().addingTimeInterval(-620)
        store.redeem(code: AppStore.cheatCode)
        store.state.cheats.warp = 1
        store.startRun(km: 5)
        now = Date()
        let run = store.state.activeRun!
        for look in SnapshotLook.allCases {
            try await snapshot("run-no-goal", look, wait: 1.5) { dress(ActiveRunView(run: run)) }
        }
        try await snapshot("run-no-goal-small", size: CGSize(width: 375, height: 667), wait: 1.5) { dress(ActiveRunView(run: run)) }
    }

    func testJourneyAndPassportRendering() async throws {
        for look in SnapshotLook.allCases {
            try await snapshot("journey", look, wait: 1) { dress(JourneyView()) }
            try await snapshot("passport", look, wait: 1) { dress(PassportView()) }
        }
    }

    func testSummaryDetailsRendering() async throws {
        let record = store.state.runs[0]
        for look in SnapshotLook.allCases {
            try await snapshot("summary-full", look, size: CGSize(width: 393, height: 2600), wait: 1) {
                dress(RunSummaryView(record: record, isNew: false, onDone: {}, exporter: RecapExportStore(map: { _ in nil })))
            }
        }
    }

    func testDurationsAreSpokenInWords() {
        XCTAssertEqual(Fmt.spoken(5_700), "1 hour, 35 minutes")
        XCTAssertEqual(Fmt.spoken(600), "10 minutes")
    }

    func testSpokenDurationsMatchTheVisibleOnes() {
        for (seconds, visible, spoken) in [(0, "0s", "0 seconds"), (49, "49s", "49 seconds"), (59.6, "1 min", "1 minute"),
                                           (1_790, "29 min", "29 minutes"), (3_599, "59 min", "59 minutes"),
                                           (3_600, "1h", "1 hour"), (5_390, "1h 29m", "1 hour, 29 minutes")] {
            XCTAssertEqual(Fmt.duration(seconds), visible)
            XCTAssertEqual(Fmt.spoken(seconds), spoken)
        }
    }
}
