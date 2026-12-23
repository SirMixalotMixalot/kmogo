import SwiftUI
import XCTest
@testable import Roam

@MainActor
final class RunSetupTests: XCTestCase {
    private let defaults = UserDefaults.standard
    private var savedLength: (Any?, Any?)

    override func setUp() async throws {
        savedLength = (defaults.object(forKey: RunLengthPreferences.presetKey), defaults.object(forKey: RunLengthPreferences.minutesKey))
    }

    override func tearDown() async throws {
        defaults.set(savedLength.0, forKey: RunLengthPreferences.presetKey)
        defaults.set(savedLength.1, forKey: RunLengthPreferences.minutesKey)
    }

    private func store(routeKm: Double = 131.2) async -> AppStore {
        let store = AppStore(fileURL: nil, routeProvider: { a, b in RouteResult(path: [a, b], km: routeKm, mode: .foot) },
                             placeNamer: { _ in nil }, notificationsEnabled: false)
        store.completeOnboarding(name: "Runner", home: Cities.city(id: "toronto")!, pace: 360)
        await store.setDestination(Cities.city(id: "niagara")!)
        return store
    }

    private func setup(_ store: AppStore) -> some View {
        TabView {
            RunSetupView().tabItem { Label("Run", systemImage: "figure.run") }
            Text("Journey").tabItem { Label("Journey", systemImage: "map.fill") }
        }.tint(Theme.accent).environment(store).environment(AccountStore())
    }

    func testFortyFiveMinutesFollowsYourPace() {
        XCTAssertEqual(RunPreset.fortyFive.km(pace: 360, customMinutes: 60), 7.5)
        XCTAssertEqual(RunPreset.fortyFive.km(pace: 270, customMinutes: 60) * 270, 45 * 60)
        XCTAssertEqual(RunPreset.fiveK.km(pace: 270, customMinutes: 60), 5)
        XCTAssertEqual(RunPreset.custom.km(pace: 360, customMinutes: 90), 15)
    }

    func testAShortRouteShowsTheLengthYouWillReallyGet() async throws {
        func detail(_ preset: RunPreset, _ remaining: Double?) -> String {
            preset.detail(pace: 360, customMinutes: 600, remainingKm: remaining)
        }
        XCTAssertEqual(detail(.custom, 67.2), "6h 43m")
        XCTAssertEqual(detail(.custom, 200), "10h")
        XCTAssertEqual(detail(.tenK, 5.75), "34 min")
        XCTAssertEqual(detail(.tenK, nil), "1h")
        XCTAssertEqual(detail(.fortyFive, 100), "7.5 km")
        XCTAssertEqual(detail(.fortyFive, 5), "30 min")

        let store = await store(routeKm: 67.2)
        defaults.set(RunPreset.custom.rawValue, forKey: RunLengthPreferences.presetKey)
        defaults.set(600.0, forKey: RunLengthPreferences.minutesKey)
        for look in SnapshotLook.allCases {
            try await snapshot("setup-short-route", look, size: CGSize(width: 393, height: 1500), wait: 1) { setup(store) }
            try await snapshot("setup-narrow", look, size: CGSize(width: 320, height: 1500), wait: 1) { setup(store) }
        }
    }

    /// Start sits above the tab bar without scrolling, and the last length is still chosen.
    func testSetupRendering() async throws {
        let store = await store()
        defaults.set(RunPreset.custom.rawValue, forKey: RunLengthPreferences.presetKey)
        defaults.set(95.0, forKey: RunLengthPreferences.minutesKey)
        for look in SnapshotLook.allCases { try await snapshot("setup", look, wait: 1) { setup(store) } }
    }
}
