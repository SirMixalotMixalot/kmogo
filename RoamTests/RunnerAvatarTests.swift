import XCTest
import SwiftUI
import UIKit
@testable import Roam

@MainActor
final class RunnerAvatarTests: XCTestCase {
    private func makeStore() -> AppStore {
        let store = AppStore(fileURL: nil, routeProvider: { a, b in
            RouteResult(path: [a, b], km: 100, mode: .foot)
        }, notificationsEnabled: false)
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        return store
    }

    private func pixels(_ view: some View) throws -> Data {
        let renderer = ImageRenderer(content: view.frame(width: 60, height: 60))
        renderer.scale = 2
        return try XCTUnwrap(renderer.uiImage?.pngData())
    }

    func testEveryIconExistsAndHasItsOwnName() {
        for icon in RunnerIcon.allCases { XCTAssertNotNil(UIImage(systemName: icon.symbol), icon.symbol) }
        XCTAssertEqual(Set(RunnerIcon.allCases.map(\.label)).count, RunnerIcon.allCases.count)
    }

    func testAChosenIconIsSavedAndUnknownOrMissingOnesFallBackToTheRunner() throws {
        let store = makeStore()
        XCTAssertEqual(store.state.profile?.icon, .runner)
        store.updateProfile { $0.runnerIcon = RunnerIcon.tortoise.rawValue }
        let restored = try JSONDecoder().decode(GameState.self, from: JSONEncoder().encode(store.state))
        XCTAssertEqual(restored.profile?.icon, .tortoise)
        let old = Data(#"{"name":"R","paceSecPerKm":360,"homeCityID":"waterloo","strictMode":false}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(Profile.self, from: old).icon, .runner)
        var newer = try JSONDecoder().decode(Profile.self, from: old)
        newer.runnerIcon = "hoverboard"
        XCTAssertEqual(newer.icon, .runner)
    }

    func testTheMarkerDrawnOnMapsFollowsTheChoice() throws {
        let store = makeStore()
        let before = try pixels(RunnerDot(size: 48).environment(store))
        XCTAssertEqual(before, try pixels(RunnerDot(size: 48)), "Without a store it draws the default")
        store.updateProfile { $0.runnerIcon = RunnerIcon.book.rawValue }
        XCTAssertNotEqual(before, try pixels(RunnerDot(size: 48).environment(store)))
    }
}
