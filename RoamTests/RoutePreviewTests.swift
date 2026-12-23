import SwiftUI
import XCTest
@testable import Roam

@MainActor
final class RoutePreviewTests: XCTestCase {
    private let niagara = Cities.city(id: "niagara")!
    private let hamilton = Cities.city(id: "hamilton")!
    private var requests = 0

    private func app() -> AppStore {
        let store = AppStore(fileURL: nil, routeProvider: { a, b in
            self.requests += 1
            return RouteResult(path: [a, b], km: 131.2, mode: .foot)
        }, placeNamer: { _ in "Along the road" }, notificationsEnabled: false)
        store.completeOnboarding(name: "Runner", home: Cities.city(id: "toronto")!, pace: 360)
        return store
    }

    func testPreviewShowsTheRealRouteWithoutMovingAndIsReusedWhenConfirmed() async throws {
        let store = app()
        let found = await store.previewRoute(to: niagara)
        let preview = try XCTUnwrap(found)
        XCTAssertNil(store.state.currentLeg, "Looking at a city doesn't choose it")
        XCTAssertFalse(store.isRouting)
        XCTAssertEqual(preview.message(pace: 360), "The real route is 131.2 km, about 13h 7m of study at your pace.")

        await store.changeDestination(niagara, preview: preview)
        let leg = try XCTUnwrap(store.state.currentLeg)
        XCTAssertEqual(requests, 1, "Confirming doesn't ask Apple Maps again")
        XCTAssertEqual(leg.totalKm, 131.2)
        XCTAssertEqual(store.toGo(leg), "131.2 km to go · about 13h 7m of study · On foot")
    }

    func testPreviewingAnotherCityMidRouteKeepsTheCurrentJourney() async throws {
        let store = app()
        await store.setDestination(niagara)
        store.state.currentLeg?.progressKm = 40
        let before = store.state
        let found = await store.previewRoute(to: hamilton)
        let preview = try XCTUnwrap(found)
        XCTAssertEqual(store.state.currentLeg, before.currentLeg)
        XCTAssertEqual(preview.start, before.currentLeg?.currentCoordinate)
        await store.changeDestination(hamilton, preview: preview)
        XCTAssertEqual(store.state.currentLeg?.to.id, "hamilton")
        XCTAssertEqual(requests, 2)
    }

    func testAStalePreviewIsLookedUpAgain() async throws {
        let store = app()
        let found = await store.previewRoute(to: niagara)
        let preview = try XCTUnwrap(found)
        store.state.currentCity = Cities.waterloo
        await store.changeDestination(niagara, preview: preview)
        XCTAssertEqual(requests, 2)
        XCTAssertEqual(store.state.currentLeg?.path.first, Cities.waterloo.coordinate)
        // Nor does a route to one city stand in for another.
        await store.changeDestination(hamilton, preview: preview)
        XCTAssertEqual(requests, 3)
    }

    func testDistanceAlreadyRunComesOffThePreview() async throws {
        let store = app()
        store.state.bankedKm = 31.2
        let found = await store.previewRoute(to: niagara)
        let preview = try XCTUnwrap(found)
        XCTAssertEqual(preview.message(pace: 360),
            "The real route is 131.2 km. You’ve already run 31.2 km of it, so that leaves about 10h of study at your pace.")
        XCTAssertEqual(store.state.bankedKm, 31.2)
        await store.changeDestination(niagara, preview: preview)
        XCTAssertEqual(try XCTUnwrap(store.state.currentLeg).remainingKm, preview.kmToGo, accuracy: 0.001)

        let covered = RoutePreview(city: niagara, start: preview.start, route: preview.route, bankedKm: 200)
        XCTAssertEqual(covered.message(pace: 360), "The real route is 131.2 km. You’ve already run far enough to get there.")
    }

    /// Whatever the preview promises about arriving is what confirming does, from rest and mid-route.
    func testThePreviewAndTheJourneyAgreeOnArriving() async throws {
        for (banked, arrives) in [(131.2, true), (131.17, true), (131.1, false), (0, false)] {
            for midRoute in [false, true] {
                let store = app()
                if midRoute {
                    await store.setDestination(hamilton)
                    store.state.currentLeg?.progressKm = 10
                }
                store.state.bankedKm = banked
                let found = await store.previewRoute(to: niagara)
                let preview = try XCTUnwrap(found)
                XCTAssertEqual(preview.message(pace: 360).contains("far enough"), arrives, "\(banked) km")
                await store.changeDestination(niagara, preview: preview)
                XCTAssertEqual(store.state.currentLeg == nil, arrives, "\(banked) km, mid-route \(midRoute)")
                XCTAssertEqual(store.state.currentCity?.id == "niagara", arrives)
            }
        }
        // A route shorter than the tolerance still needs some distance run.
        let short = RoutePreview(city: niagara, start: niagara.coordinate, route: RouteResult(path: [], km: 0.04, mode: .foot), bankedKm: 0)
        XCTAssertFalse(short.message(pace: 360).contains("far enough"))
    }

    func testAMissingRoadLeavesTheJourneyAloneAndSaysWhy() async {
        let store = app()
        store.routeProvider = { _, _ in .unavailable }
        let preview = await store.previewRoute(to: niagara)
        XCTAssertNil(preview)
        XCTAssertNotNil(store.routeError)
        XCTAssertFalse(store.isRouting)
    }

    /// Closes the picker while Apple Maps is still looking, then lets the lookup fail late.
    func testClosingThePickerStopsItsLookupAtOnce() async throws {
        for swiped in [false, true] {
            let store = app()
            let found = await store.previewRoute(to: niagara)
            store.state.currentCity = Cities.waterloo // The preview no longer applies, so confirming looks again.
            let started = expectation(description: "Route requested")
            var answer: CheckedContinuation<RouteResult, Never>?
            store.routeProvider = { _, _ in await withCheckedContinuation { answer = $0; started.fulfill() } }
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.rootViewController = UIHostingController(rootView: Color.clear.sheet(isPresented: .constant(true)) {
                DestinationPicker(preview: found).environment(store)
            })
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            try await topAlert(in: window).press("Go to Niagara Falls")
            await fulfillment(of: [started], timeout: 3)
            XCTAssertTrue(store.isRouting)
            if swiped {
                window.rootViewController?.dismiss(animated: false)
                try await Task.sleep(for: .seconds(0.3))
            } else {
                try pressCancel(in: XCTUnwrap(window.rootViewController?.presentedViewController?.view))
            }
            XCTAssertFalse(store.isRouting, "Start and the city list work again without waiting for the answer")
            answer?.resume(returning: .unavailable)
            try await Task.sleep(for: .seconds(0.3))
            XCTAssertNil(store.routeError, "A late failure doesn't interrupt another screen")
            XCTAssertNil(store.state.currentLeg)
        }
    }

    private func pressCancel(in view: UIView) throws {
        func bars(_ view: UIView) -> [UINavigationBar] {
            (view as? UINavigationBar).map { [$0] } ?? view.subviews.flatMap(bars)
        }
        let item = try XCTUnwrap(bars(view).first?.topItem?.leadingItemGroups.first?.barButtonItems.first)
        UIApplication.shared.sendAction(try XCTUnwrap(item.action), to: item.target, from: item, for: nil)
    }

    func testACancelledLookupCannotDisturbTheNextOne() async throws {
        let store = app()
        var answers: [CheckedContinuation<RouteResult, Never>] = []
        store.routeProvider = { _, _ in await withCheckedContinuation { answers.append($0) } }
        let first = Task { await store.previewRoute(to: self.niagara) }
        while answers.count < 1 { await Task.yield() }
        store.cancelRouting()
        let second = Task { await store.previewRoute(to: self.hamilton) }
        while answers.count < 2 { await Task.yield() }
        answers[0].resume(returning: .unavailable)
        let stale = await first.value
        XCTAssertNil(stale)
        XCTAssertNil(store.routeError)
        XCTAssertTrue(store.isRouting, "The second lookup is still going")
        answers[1].resume(returning: RouteResult(path: [Cities.waterloo.coordinate, hamilton.coordinate], km: 70, mode: .foot))
        let found = await second.value
        XCTAssertEqual(found?.city.id, "hamilton")
        XCTAssertFalse(store.isRouting)
    }

    func testEstimatesAreRounded() {
        XCTAssertEqual([0.2, 7.4, 82.6, 417, 3_372].map(Fmt.roughKm), [1, 7, 85, 420, 3_350])
        XCTAssertEqual([100, 1_500, 9_300, 29_736].map(Fmt.roughDuration), ["5 min", "25 min", "2h 30m", "8h"])
    }

    func testDestinationScreensRender() async throws {
        let store = app()
        for look in SnapshotLook.allCases {
            try await snapshot("destination-list", look) { DestinationPicker().environment(store).tint(Theme.orange) }
        }
        let found = await store.previewRoute(to: niagara)
        let preview = try XCTUnwrap(found)
        for look in [SnapshotLook.light, .largest] {
            try await snapshot("destination-confirm", look, wait: 1.5) {
                DestinationPicker(preview: preview).environment(store).tint(Theme.orange)
            }
        }
        await store.changeDestination(niagara, preview: preview)
        for look in SnapshotLook.allCases {
            try await snapshot("setup-to-go", look, wait: 1) {
                RunSetupView().environment(store).environment(AccountStore()).tint(Theme.orange)
            }
        }
        try await snapshot("journey-to-go", wait: 1) {
            JourneyView().environment(store).environment(AccountStore()).tint(Theme.orange)
        }
    }
}
