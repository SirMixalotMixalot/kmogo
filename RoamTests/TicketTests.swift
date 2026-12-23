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
        for (km, expected) in [(100.0, nil), (60.3, nil), (60.04, .train), (45.1, .train), (45, nil), (20, nil), (15, .bus), (3, .bus)] as [(Double, Transit?)] {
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

    /// Tries every mix of tickets at every distance, so the mark never sits on the dearer choice.
    func testBestValueIsNeverBeatenByRepeatingCheaperTickets() async {
        let store = app()
        await store.setDestination(Cities.city(id: "toronto")!)
        store.state.currentLeg?.totalKm = 200
        var marked = Set<Transit>()
        for tenth in 1...2_000 {
            let km = Double(tenth) / 10
            store.state.currentLeg?.progressKm = 200 - km
            var cheapest = Int.max, single = [Transit: Int]()
            for buses in 0...14 {
                for trains in 0...4 {
                    for planes in 0...1 where planes == 1 || km - Double(buses * 15 + trains * 60) < 0.049 {
                        let cost = buses * 80 + trains * 300 + planes * 900
                        if buses + trains + planes == 1 { single[buses == 1 ? .bus : trains == 1 ? .train : .plane] = cost }
                        else { cheapest = min(cheapest, cost) }
                    }
                }
            }
            let best = single.min { $0.value < $1.value }
            let expected = single.count > 1 && best!.value < cheapest ? best!.key : nil
            XCTAssertEqual(store.bestValueTicket, expected, "\(km) km")
            if let expected { marked.insert(expected) }
        }
        XCTAssertEqual(marked, [.bus, .train])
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

    /// Partway along a route, a confirmed change still waits for the name of the spot it starts from.
    func testNoRideIsLostToADestinationChangeInFlight() async throws {
        for cancelled in [false, true] {
            let store = app(coins: 1_000)
            await store.setDestination(Cities.city(id: "toronto")!)
            store.state.currentLeg?.progressKm = 20
            let naming = expectation(description: "Naming the spot")
            var answer: CheckedContinuation<String?, Never>?
            store.placeNamer = { _ in await withCheckedContinuation { answer = $0; naming.fulfill() } }
            let change = Task { await store.changeDestination(Cities.city(id: "ottawa")!) }
            await fulfillment(of: [naming], timeout: 2)
            XCTAssertNil(store.buy(.bus))
            XCTAssertEqual(store.ticketBlock(.bus), .routing)
            XCTAssertEqual(store.state.coins, 1_000)
            if cancelled {
                store.cancelRouting()
                XCTAssertNotNil(store.buy(.bus))
            }
            answer?.resume(returning: "Grafton")
            await change.value
            let leg = try XCTUnwrap(store.state.currentLeg)
            XCTAssertEqual(leg.to.id, cancelled ? "toronto" : "ottawa")
            XCTAssertEqual(leg.progressKm, cancelled ? 35 : 0, "The ride counts, or was never sold")
            XCTAssertEqual(store.state.coins, cancelled ? 920 : 1_000)
        }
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

    func testARideThatArrivesNamesTheOtherNewCities() async throws {
        let store = app(coins: 10_000)
        store.routeProvider = { a, b in RouteResult(path: [a, Cities.city(id: "guelph")!.coordinate, b], km: 70, mode: .road) }
        await store.setDestination(Cities.city(id: "toronto")!)
        let first = try XCTUnwrap(store.buy(.plane))
        XCTAssertEqual(store.arrivedCity?.id, "toronto")
        XCTAssertEqual(first.arrivalMessage(store.arrivalVisit), "New city added to your passport. Also new on the way: Guelph.")
        await store.setDestination(Cities.waterloo)
        let back = try XCTUnwrap(store.buy(.plane))
        XCTAssertEqual(back.arrivalMessage(store.arrivalVisit), "Already in your passport.")
    }

    func testShopRenders() async throws {
        let store = app(routeKm: 50, coins: 260)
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
