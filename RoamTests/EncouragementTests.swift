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

    func testTheSummaryAddsUpTodayTheTripAndTheCoins() throws {
        func words(_ record: RunRecord, isNew: Bool = true, arrived: City? = nil, visit: CityVisit = .new) -> SummaryHighlights {
            SummaryHighlights(record: record, isNew: isNew, arrivedCity: arrived, visit: visit, state: store.state, pace: store.pace, now: now)
        }
        now = Calendar.current.startOfDay(for: now) + 12 * 3600 // Never crosses midnight.
        let first = study(minutes: 25)
        let early = study(minutes: 20)
        XCTAssertEqual(words(early).today, "Today: 45 min")
        XCTAssertEqual(words(early).distance, "\(Fmt.km(early.distanceKm)) km closer to \(early.legTo)")
        XCTAssertEqual(words(early).coins, "+\(early.coins) coins to spend on tickets")
        XCTAssertEqual(words(early).coinsNote, "Sessions that end early earn half the coins.")
        XCTAssertNotNil(words(early).forecast)

        var finished = first
        finished.completed = true
        finished.coins = 1
        XCTAssertEqual(words(finished).coins, "+1 coin to spend on tickets")
        XCTAssertNil(words(finished).coinsNote)
        finished.coins = 0
        XCTAssertEqual(words(finished).coins, "No coins this time")
        let reached = try XCTUnwrap(Cities.all.first { $0.name == first.legTo })
        XCTAssertTrue(words(finished, arrived: reached).distance.hasSuffix("km, all the way to \(first.legTo)"))

        XCTAssertTrue(words(finished, arrived: reached, visit: .edge).distance.hasSuffix("km closer to \(first.legTo)"),
                      "The edge of a city still has some way to go")

        now += 3 * 86_400
        XCTAssertNil(words(first, isNew: false).today, "An older session says nothing about today")
        XCTAssertNil(words(first, isNew: false).forecast)
        store.state.runs = [first].map { var cheat = $0; cheat.cheated = true; return cheat }
        XCTAssertNil(words(first).today, "A cheat session must not read as nothing studied")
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
