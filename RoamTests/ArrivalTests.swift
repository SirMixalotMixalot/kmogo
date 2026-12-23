import SwiftUI
import XCTest
@testable import Roam

@MainActor
final class ArrivalTests: XCTestCase {
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private let toronto = Cities.city(id: "toronto")!

    private func app() -> AppStore {
        let store = AppStore(fileURL: nil, routeProvider: { a, b in RouteResult(path: [a, b], km: 100, mode: .foot) },
                             placeNamer: { _ in nil }, notificationsEnabled: false)
        store.clock = { self.now }
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        store.state.coins = 10_000
        return store
    }

    private func run(_ store: AppStore, km: Double) {
        store.startRun(km: km)
        now += km * 360
        store.tick()
    }

    func testFirstArrivalInOneRunIsANewCity() async {
        let store = app()
        await store.setDestination(toronto)
        run(store, km: 100)
        XCTAssertEqual(store.arrivedCity?.id, "toronto")
        XCTAssertEqual(store.arrivalVisit, .new)
    }

    func testComingBackIsAReturnVisitByRunAndByTicket() async {
        let store = app()
        await store.setDestination(toronto)
        run(store, km: 100)
        now += 60
        await store.setDestination(Cities.waterloo)
        run(store, km: 100)
        XCTAssertEqual(store.arrivedCity?.id, "waterloo")
        XCTAssertEqual(store.arrivalVisit, .returning, "Home was collected at the start")
        now += 60
        await store.setDestination(toronto)
        store.buy(.plane)
        XCTAssertEqual(store.arrivedCity?.id, "toronto")
        XCTAssertEqual(store.arrivalVisit, .returning)
        XCTAssertEqual(store.state.cities.filter { $0.id == "toronto" }.count, 1)
        // A new city afterwards is new again.
        now += 60
        await store.setDestination(Cities.city(id: "ottawa")!)
        store.buy(.plane)
        XCTAssertEqual(store.arrivalVisit, .new)
    }

    /// Toronto's passport area is 18 km wide, so most people are stamped a run or two before arriving.
    func testReachingTheOutskirtsAndThenArrivingSayDifferentThings() async {
        let store = app()
        await store.setDestination(toronto)
        run(store, km: 90)
        XCTAssertEqual(store.arrivedCity?.id, "toronto")
        XCTAssertEqual(store.arrivalVisit.title(toronto), "You reached the edge of Toronto!")
        XCTAssertEqual(store.arrivalVisit.passportNote, "New city added to your passport.")
        XCTAssertNotNil(store.state.currentLeg)
        run(store, km: 10)
        XCTAssertNil(store.state.currentLeg)
        XCTAssertEqual(store.arrivalVisit, .alreadyStamped)
        XCTAssertEqual(store.arrivalVisit.title(toronto), "You made it to Toronto!")
        XCTAssertEqual(store.arrivalVisit.passportNote, "Already in your passport.")
    }

    func testAStampFromTheOutskirtsIsNotAnEarlierVisitAfterADetour() async {
        let store = app()
        await store.setDestination(toronto)
        run(store, km: 90)
        now += 60
        await store.changeDestination(Cities.city(id: "ottawa")!)
        now += 60
        await store.changeDestination(toronto)
        store.buy(.plane)
        XCTAssertEqual(store.arrivedCity?.id, "toronto")
        XCTAssertEqual(store.arrivalVisit, .alreadyStamped)
    }

    func testSavedJourneysKnowTheirEarlierArrivals() async throws {
        let store = app()
        await store.setDestination(toronto)
        store.buy(.plane)
        now += 60
        await store.setDestination(Cities.city(id: "ottawa")!)
        store.buy(.plane)
        now += 60
        let saved = try JSONEncoder().encode(store.state)
        for (arrivals, expected) in [(true, CityVisit.returning), (false, .alreadyStamped)] {
            let reopened = app()
            reopened.state = try JSONDecoder().decode(GameState.self, from: saved)
            // Without a recorded arrival, a stamp alone doesn't claim a return.
            if !arrivals { reopened.state.completedLegs = [] }
            await reopened.setDestination(toronto)
            reopened.buy(.plane)
            XCTAssertEqual(reopened.arrivalVisit, expected)
        }
    }

    func testAnEarlierArrivalIsNotAnnouncedByTheNextRide() async throws {
        let store = app()
        store.state.cheats.unlocked = true
        await store.setDestination(toronto)
        store.cheatTeleport()
        await store.setDestination(Cities.city(id: "ottawa")!)
        let receipt = try XCTUnwrap(store.buy(.bus))
        XCTAssertNil(store.arrivedCity, "The Shop shows the receipt when there's no arrival")
        XCTAssertTrue(receipt.message.contains("closer to Ottawa"))
    }

    /// Run, Journey and the Shop all open this picker, so it announces its own arrivals.
    func testArrivingFromThePickerIsAnnouncedThere() async throws {
        let store = app()
        store.state.bankedKm = 100
        let preview = await store.previewRoute(to: toronto)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Color.clear.sheet(isPresented: .constant(true)) {
            DestinationPicker(preview: preview).environment(store)
        })
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        func alert() async throws -> UIAlertController {
            try await Task.sleep(for: .seconds(1.5))
            var top = window.rootViewController
            while let next = top?.presentedViewController { top = next }
            return try XCTUnwrap(top as? UIAlertController, "No alert is showing")
        }
        /// UIKit has no public way to press an alert's button from a test.
        func press(_ title: String, in alert: UIAlertController) throws {
            typealias Handler = @convention(block) (UIAlertAction) -> Void
            let action = try XCTUnwrap(alert.actions.first { $0.title == title })
            let handler = try XCTUnwrap(action.value(forKey: "handler").map { unsafeBitCast($0 as AnyObject, to: Handler.self) })
            alert.dismiss(animated: false) { handler(action) }
        }
        try press("Go to Toronto", in: await alert())
        let arrival = try await alert()
        XCTAssertEqual(store.state.currentCity?.id, "toronto")
        XCTAssertEqual(arrival.title, "🏙️ You made it to Toronto!")
        XCTAssertEqual(arrival.message, "New city added to your passport.")
        XCTAssertEqual(arrival.actions.map(\.title), ["Choose next city", "Not now"])
    }

    func testArrivalScreensRender() async throws {
        let store = app()
        await store.setDestination(toronto)
        run(store, km: 100)
        func summary() throws -> some View {
            RunSummaryView(record: try XCTUnwrap(store.state.runs.first), arrivedCity: store.arrivedCity, isNew: true) {}
                .environment(store).environment(GroupRunStore()).tint(Theme.orange)
        }
        try await snapshot("arrival-new", wait: 1) { try! summary() }
        let halfway = app()
        await halfway.setDestination(toronto)
        run(halfway, km: 90)
        try await snapshot("arrival-edge") {
            ArrivalCard(city: toronto).padding().environment(halfway).tint(Theme.orange)
        }
        now += 60
        await store.setDestination(Cities.waterloo)
        run(store, km: 100)
        for look in SnapshotLook.allCases { try await snapshot("arrival-return", look, wait: 1) { try! summary() } }
        try await snapshot("arrival-card", .largest) {
            ArrivalCard(city: Cities.city(id: "sf")!).padding().environment(store).tint(Theme.orange)
        }
        try await snapshot("arrival-shop-alert", wait: 1.5) {
            ShopView().arrivalAlert(.constant(Cities.waterloo)).environment(store).tint(Theme.orange)
        }
        await store.setDestination(Cities.city(id: "ottawa")!)
        try await snapshot("arrival-next-chosen", wait: 1) { try! summary() }
    }
}
