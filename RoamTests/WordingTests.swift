import SwiftUI
import XCTest
@testable import Roam

@MainActor
final class WordingTests: XCTestCase {
    func testSessionCountReadsNaturally() {
        XCTAssertEqual(PassportView.historyTitle(count: 0), "Your study sessions")
        XCTAssertEqual(PassportView.historyTitle(count: 1), "View your session")
        XCTAssertEqual(PassportView.historyTitle(count: 7), "View all 7 sessions")
    }

    func testSettingsExplainPace() async throws {
        let store = AppStore(fileURL: nil, notificationsEnabled: false)
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 390)
        for look in SnapshotLook.allCases {
            try await snapshot("settings", look) { SettingsView().tint(Theme.orange).environment(store).environment(AccountStore()) }
        }
    }
}
