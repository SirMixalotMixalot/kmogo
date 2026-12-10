import XCTest
@testable import Roam

@MainActor
final class RouteReliabilityTests: XCTestCase {
    private let toronto = Cities.city(id: "toronto")!

    private func app() -> AppStore {
        let store = AppStore(fileURL: nil, routeProvider: { a, b in
            RouteResult(path: [a, b], km: Geo.distanceKm(a, b), mode: .foot)
        }, placeNamer: { _ in "Along the road" }, notificationsEnabled: false)
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        return store
    }

    func testUnavailableRouteDoesNotCreateAnOceanJourney() async {
        let store = app()
        store.routeProvider = { _, _ in .unavailable }
        await store.setDestination(Cities.city(id: "la")!)
        XCTAssertNil(store.state.currentLeg)
        XCTAssertNotNil(store.routeError)
        XCTAssertEqual(store.currentCoordinate, Cities.waterloo.coordinate)
    }

    func testFailedChangePreservesJourneyAndBankedDistance() async throws {
        let store = app()
        await store.setDestination(toronto)
        store.state.currentLeg?.progressKm = 12
        store.state.bankedKm = 3
        let before = try XCTUnwrap(store.state.currentLeg)
        store.routeProvider = { _, _ in .unavailable }
        await store.changeDestination(Cities.city(id: "vancouver")!)
        XCTAssertEqual(store.state.currentLeg, before)
        XCTAssertEqual(store.state.bankedKm, 3)
        XCTAssertNotNil(store.routeError)
    }

    func testLegacyGreatCircleCannotStartAndCanBeReplacedWithRoad() async {
        let store = app()
        await store.setDestination(toronto)
        store.state.currentLeg?.mode = .greatCircle
        store.startRun(km: 5)
        XCTAssertNil(store.state.activeRun)
        await store.changeDestination(toronto)
        XCTAssertEqual(store.state.currentLeg?.mode, .foot)
        store.startRun(km: 5)
        XCTAssertNotNil(store.state.activeRun)
    }

    func testTicketPassingTorontoCollectsCityBeforeDestinationAndDoesNotDuplicate() async {
        let store = app()
        let end = Cities.city(id: "ottawa")!
        store.routeProvider = { a, b in
            RouteResult(path: [a, self.toronto.coordinate, b], km: 500, mode: .road)
        }
        await store.setDestination(end)
        store.state.coins = 100_000
        // A full-leg ticket must collect cities on the route as well as Ottawa.
        store.buy(.plane)
        XCTAssertTrue(store.state.cities.contains { $0.id == "toronto" })
        XCTAssertTrue(store.state.cities.contains { $0.id == "ottawa" })
        XCTAssertEqual(store.state.cities.filter { $0.id == "toronto" }.count, 1)
    }

    func testLegacyOffshorePositionRepairsFromKnownCityAndRetainsEarnedDistance() async {
        let store = app()
        await store.setDestination(toronto)
        store.state.currentLeg?.mode = .greatCircle
        store.state.currentLeg?.path = [Cities.waterloo.coordinate, Coordinate(lat: 10, lon: -40), toronto.coordinate]
        store.state.currentLeg?.progressKm = 20
        store.state.bankedKm = 3
        var requestedStart: Coordinate?
        store.routeProvider = { a, b in
            requestedStart = a
            return RouteResult(path: [a, b], km: 100, mode: .foot)
        }
        await store.changeDestination(toronto)
        XCTAssertEqual(requestedStart, Cities.waterloo.coordinate)
        XCTAssertEqual(store.state.currentLeg?.progressKm, 23)
        XCTAssertEqual(store.state.bankedKm, 0)
        XCTAssertEqual(store.state.currentLeg?.mode, .foot)
    }

    func testCityCorridorCountsBetweenSamplesButDoesNotCollectDistantCity() {
        let west = Geo.destination(from: toronto.coordinate, bearing: 270, km: 30)
        let east = Geo.destination(from: toronto.coordinate, bearing: 90, km: 30)
        XCTAssertLessThan(Geo.distanceKm(from: toronto.coordinate, to: [west, east]), 0.2)
        XCTAssertGreaterThan(Geo.distanceKm(from: Cities.waterloo.coordinate, to: [west, east]),
                             Cities.waterloo.passportRadiusKm)
        let suburban = Geo.destination(from: toronto.coordinate, bearing: 0, km: 15)
        XCTAssertLessThan(Geo.distanceKm(from: toronto.coordinate, to: [suburban]), toronto.passportRadiusKm)
    }

    func testExistingTicketHistoryRepairsPassportOnceAndSurvivesRelaunch() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("passport-repair-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var state = GameState()
        state.currentCity = toronto
        state.transits = [TransitRecord(date: .now, kind: .plane, km: 100,
            legFrom: "Waterloo", legTo: "Toronto", path: [Cities.waterloo.coordinate, toronto.coordinate])]
        try JSONEncoder().encode(state).write(to: url)
        let first = AppStore(fileURL: url, notificationsEnabled: false)
        XCTAssertTrue(first.state.cities.contains { $0.id == "toronto" })
        let second = AppStore(fileURL: url, notificationsEnabled: false)
        XCTAssertEqual(second.state.cities, first.state.cities)
        XCTAssertEqual(second.state.passportRulesVersion, 1)
    }
}
