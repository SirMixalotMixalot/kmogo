import SwiftUI
import XCTest
@testable import Roam

@MainActor
final class TicketTests: XCTestCase {
    private func app(routeKm: Double = 100, coins: Int = 150) -> AppStore {
        let store = AppStore(fileURL: nil, routeProvider: { a, b in RouteResult(path: [a, b], km: routeKm, mode: .foot) },
                             placeNamer: { _ in nil }, notificationsEnabled: false)
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        store.state.coins = coins
        return store
    }

    func testDisabledTicketsSayWhy() async {
        let store = app(coins: 260)
        XCTAssertEqual(store.ticketBlock(.bus), .noDestination)
        XCTAssertEqual(store.ticketBlock(.bus)?.reason, "Choose a destination first")
        await store.setDestination(Cities.city(id: "toronto")!)
        XCTAssertNil(store.ticketBlock(.bus))
        XCTAssertTrue(store.canBuy(.bus))
        XCTAssertEqual(store.ticketBlock(.train)?.reason, "Need 40 more coins")
        store.state.coins = 299
        XCTAssertEqual(store.ticketBlock(.train)?.reason, "Need 1 more coin")
        store.startRun(km: 5)
        XCTAssertEqual(store.ticketBlock(.bus), .studying)
        XCTAssertFalse(store.canBuy(.bus))
    }

    func testBestValueIsTheCheapestTicketThatArrivesWhenSeveralDo() async {
        for (km, expected) in [(100.0, nil), (60.3, nil), (60.04, .train), (45, .train), (15, .bus), (3, .bus)] as [(Double, Transit?)] {
            let store = app(routeKm: km)
            XCTAssertNil(store.bestValueTicket)
            await store.setDestination(Cities.city(id: "toronto")!)
            XCTAssertEqual(store.bestValueTicket, expected, "\(km) km")
            // The mark must be true: that ticket really does arrive.
            if let expected {
                store.state.coins = expected.price
                store.buy(expected)
                XCTAssertEqual(store.state.currentCity?.id, "toronto", "\(km) km")
            }
        }
    }

    func testConfirmationShowsTheRealSavingAndReceiptShowsTheResult() async throws {
        let store = app(routeKm: 45, coins: 400)
        await store.setDestination(Cities.city(id: "tobermory")!)
        XCTAssertEqual(store.purchaseMessage(.bus),
                       "Moves you 15.0 km closer to Tobermory and saves 1h 30m of study. You’ll have 320 coins left.")
        XCTAssertEqual(store.purchaseMessage(.train),
                       "Takes you the remaining 45.0 km to Tobermory and saves 4h 30m of study. You’ll have 100 coins left.")
        let receipt = try XCTUnwrap(store.buy(.bus))
        XCTAssertEqual(receipt.title, "Bus ride done")
        XCTAssertEqual(receipt.message, "You’re 15.0 km closer to Tobermory, with 30.0 km to go. You have 320 coins left.")
        store.state.coins = 0
        XCTAssertNil(store.buy(.bus))
        XCTAssertEqual(store.state.transits.count, 1)
    }

    func testReceiptNamesCitiesPassedOnTheWay() async throws {
        let store = app()
        store.routeProvider = { a, b in RouteResult(path: [a, Cities.city(id: "guelph")!.coordinate, b], km: 70, mode: .road) }
        await store.setDestination(Cities.city(id: "toronto")!)
        store.state.coins = 1_000
        let receipt = try XCTUnwrap(store.buy(.train))
        XCTAssertTrue(receipt.newCities.contains { $0.id == "guelph" })
        XCTAssertTrue(receipt.message.contains("New in your passport: Guelph"), receipt.message)
    }

    func testShopRenders() async throws {
        let store = app(routeKm: 45, coins: 260)
        func shop(_ view: ShopView = ShopView()) -> some View { view.environment(store).tint(Theme.orange) }
        try await snapshot("shop-no-destination") { shop() }
        try await snapshot("shop-no-destination", .largest) { shop() }
        await store.setDestination(Cities.city(id: "tobermory")!)
        for look in SnapshotLook.allCases {
            // Tall enough to see all three tickets at any text size.
            try await snapshot("shop", look, size: CGSize(width: 393, height: look.type.isAccessibilitySize ? 2_600 : 852)) { shop() }
        }
        try await snapshot("shop-confirm", wait: 1.5) { shop(ShopView(confirm: .bus)) }
        let receipt = try XCTUnwrap(store.buy(.bus))
        try await snapshot("shop-receipt", wait: 1.5) { shop(ShopView(receipt: receipt)) }
    }
}
