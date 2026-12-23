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

    func testHistoryRendersAtEveryTextSize() async throws {
        let store = AppStore(fileURL: nil, notificationsEnabled: false)
        store.clock = { Date(timeIntervalSince1970: 1_800_000_000) }
        store.state.runs = [record(0, minutes: 253, host: "Mikayla"), record(1, minutes: 30, completed: false), record(2, minutes: 600)]
        for look in SnapshotLook.allCases {
            let height: CGFloat = look.type.isAccessibilitySize ? 2_600 : 1_000
            try await snapshot("history", look, size: CGSize(width: 393, height: height), wait: 0.8) {
                NavigationStack { StudySessionsView() }.environment(store).environment(GroupRunStore()).tint(Theme.orange)
            }
            try await snapshot("history-rows", look, size: CGSize(width: 393, height: look.type.isAccessibilitySize ? 1_700 : 500)) {
                List(store.state.runs) { StudySessionRow(run: $0) }
            }
        }
        // The largest size that still uses columns, on the narrowest iPhone.
        try await snapshot("history-rows-xxxl", size: CGSize(width: 375, height: 667)) {
            List(store.state.runs) { StudySessionRow(run: $0) }.dynamicTypeSize(.xxxLarge)
        }
    }
}
