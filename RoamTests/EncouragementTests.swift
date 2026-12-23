import SwiftUI
import XCTest
@testable import Roam

@MainActor
final class EncouragementTests: XCTestCase {
    private lazy var now = Date()
    private var store: AppStore!

    override func setUp() async throws {
        store = AppStore(fileURL: nil, routeProvider: { a, b in RouteResult(path: [a, b], km: 100, mode: .foot) },
                         placeNamer: { _ in nil }, notificationsEnabled: false)
        store.clock = { [unowned self] in now }
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        await store.setDestination(Cities.city(id: "toronto")!)
    }

    private func study(minutes: Double, km: Double = 5) -> RunRecord {
        store.startRun(km: km)
        now += minutes * 60
        store.finishRun(completed: false)
        return store.state.runs[0]
    }

    func testOnlyStrictModeIsNamedAsTheReason() throws {
        XCTAssertNil(study(minutes: 5).endedByStrictMode)
        store.updateProfile { $0.strictMode = true }
        store.startRun(km: 5)
        now += 600
        store.appDidBackground()
        now += 90
        store.appDidBecomeActive()
        let record = store.state.runs[0]
        XCTAssertEqual(record.endedByStrictMode, true)
        XCTAssertEqual(record.duration, 600)
        let saved = try JSONDecoder().decode(RunRecord.self, from: JSONEncoder().encode(record))
        XCTAssertEqual(saved.endedByStrictMode, true)
    }

    func testSummaryAndStudyTimeRendering() async throws {
        var strict = study(minutes: 23)
        strict.endedByStrictMode = true
        store.state.runs[0] = strict
        for look in SnapshotLook.allCases {
            try await snapshot("summary-strict", look) {
                RunSummaryView(record: strict, isNew: true, onDone: {}, exporter: RecapExportStore(map: { _ in nil }))
                    .tint(Theme.accent).environment(store).environment(GroupRunStore())
            }
            try await snapshot("study-line", look, size: CGSize(width: 393, height: 200)) {
                StudyTimeTiles(runs: store.state.runs, now: now).padding().frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
