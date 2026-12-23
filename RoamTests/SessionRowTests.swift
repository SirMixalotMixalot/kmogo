import SwiftUI
import XCTest
@testable import Roam

@MainActor
final class SessionRowTests: XCTestCase {
    private func record(_ day: Double, minutes: Double, host: String? = nil, completed: Bool = true) -> RunRecord {
        let start = Date(timeIntervalSince1970: 1_800_000_000 - day * 86_400)
        return RunRecord(startDate: start, endDate: start + minutes * 60, plannedKm: 42.195, distanceKm: minutes / 6,
            paceSecPerKm: 360, path: [Coordinate(lat: 43.46, lon: -80.52), Coordinate(lat: 43.52, lon: -80.4)],
            legFrom: "Washington, D.C.", legTo: "Philadelphia", completed: completed, groupHost: host,
            distractions: 0, coins: 50)
    }

    func testSearchFindsGoalsAndTheirResults() {
        var chemistry = record(0, minutes: 30), reading = record(1, minutes: 30)
        chemistry.studyGoal = "Finish chemistry questions 1–3"
        chemistry.goalOutcome = .notYet
        reading.studyGoal = "Read chapter 4"
        func found(_ query: String) -> [UUID] {
            SessionHistory.sections([chemistry, reading, record(2, minutes: 30)], query: query).flatMap(\.runs).map(\.id)
        }
        XCTAssertEqual(found("CHEM"), [chemistry.id])
        XCTAssertEqual(found("not yet"), [chemistry.id])
        XCTAssertEqual(found("chapter"), [reading.id])
        XCTAssertEqual(found("Philadelphia").count, 3)
    }

    func testPassportTabLooksTheSameWithOrWithoutAGoal() async throws {
        let store = AppStore(fileURL: nil, notificationsEnabled: false)
        store.clock = { Date(timeIntervalSince1970: 1_800_000_000) }
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        store.state.runs = [record(0, minutes: 30)]
        func picture() async throws -> Data? {
            try await snapshot("passport") {
                PassportView().environment(store).environment(AccountStore()).environment(GroupRunStore())
            }.pngData()
        }
        let without = try await picture()
        store.state.runs[0].studyGoal = "Private essay"
        store.state.runs[0].goalOutcome = .partly
        let with = try await picture()
        XCTAssertEqual(without, with)
    }

    func testHistoryRendersAtEveryTextSize() async throws {
        let store = AppStore(fileURL: nil, notificationsEnabled: false)
        store.clock = { Date(timeIntervalSince1970: 1_800_000_000) }
        store.state.runs = [record(0, minutes: 253, host: "Mikayla"), record(1, minutes: 30, completed: false), record(2, minutes: 600)]
        store.state.runs[0].studyGoal = "Finish chemistry questions 1–3 and check every answer against the notes"
        store.state.runs[0].goalOutcome = .partly
        store.state.runs[1].studyGoal = "Read chapter 4"
        for look in SnapshotLook.allCases {
            let height: CGFloat = look.type.isAccessibilitySize ? 2_600 : 1_000
            try await snapshot("history", look, size: CGSize(width: 393, height: height), wait: 0.8) {
                NavigationStack { StudySessionsView() }.environment(store).environment(GroupRunStore()).tint(Theme.accent)
            }
            try await snapshot("history-rows", look, size: CGSize(width: 393, height: look.type.isAccessibilitySize ? 1_700 : 500)) {
                List(store.state.runs) { StudySessionRow(run: $0, showsGoal: true) }
            }
        }
        // The largest size that still uses columns, on the narrowest iPhone.
        try await snapshot("history-rows-xxxl", size: CGSize(width: 375, height: 667)) {
            List(store.state.runs) { StudySessionRow(run: $0, showsGoal: true) }.dynamicTypeSize(.xxxLarge)
        }
    }
}
