import XCTest
@testable import Roam

@MainActor
final class StartCityTests: XCTestCase {
    private var now = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeStore(home: String = "ottawa") -> AppStore {
        let store = AppStore(fileURL: nil, routeProvider: { a, b in
            RouteResult(path: [a, b], km: 100, mode: .foot)
        }, notificationsEnabled: false)
        store.clock = { self.now }
        store.completeOnboarding(name: "Runner", home: Cities.city(id: home)!, pace: 360)
        return store
    }

    func testPickerOffersEveryCityOnceAndSearchesNamesRegionsAndAccents() {
        let all = StartCityPicker.groups(matching: "").flatMap(\.cities)
        XCTAssertEqual(all.map(\.id).sorted(), Cities.all.map(\.id).sorted())
        XCTAssertEqual(StartCityPicker.groups(matching: " montreal ").flatMap(\.cities).map(\.id), ["montreal"])
        XCTAssertTrue(StartCityPicker.groups(matching: "alberta").flatMap(\.cities).allSatisfy { $0.region == "Alberta" })
        XCTAssertFalse(StartCityPicker.groups(matching: "alberta").isEmpty)
        XCTAssertTrue(StartCityPicker.groups(matching: "zzzz").isEmpty)
    }

    func testChangingTheStartReplacesItsBadgeAndClearsAnUnusedRoute() async {
        let store = makeStore()
        await store.setDestination(Cities.city(id: "toronto")!)
        XCTAssertTrue(store.canChangeStartCity)
        store.changeStartCity(to: Cities.city(id: "vancouver")!)
        XCTAssertEqual(store.state.currentCity?.id, "vancouver")
        XCTAssertEqual(store.state.profile?.homeCityID, "vancouver")
        XCTAssertEqual(store.state.cities.map(\.city.id), ["vancouver"], "The unused start leaves no badge behind")
        XCTAssertNil(store.state.currentLeg)
    }

    func testTheStartIsFixedOnceAJourneyBegins() async {
        let store = makeStore()
        await store.setDestination(Cities.city(id: "toronto")!)
        store.startRun(km: 5)
        XCTAssertFalse(store.canChangeStartCity)
        now += 600
        store.finishRun(completed: false)
        XCTAssertFalse(store.canChangeStartCity)
        store.changeStartCity(to: Cities.city(id: "vancouver")!)
        XCTAssertEqual(store.state.currentCity?.id, "ottawa")
        XCTAssertNotNil(store.state.currentLeg)
    }
}
