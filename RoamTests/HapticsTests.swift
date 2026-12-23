import XCTest
@testable import Roam

@MainActor
final class HapticsTests: XCTestCase {
    private var now = Date(timeIntervalSince1970: 1_800_000_000)

    /// Runs an action on the real store and reports the cue it would play.
    private func cue(_ store: AppStore, _ action: () async -> Void) async -> HapticCue? {
        let before = store.hapticMoment
        await action()
        return HapticMoment.cue(from: before, to: store.hapticMoment)
    }

    private func makeStore() -> AppStore {
        let store = AppStore(fileURL: nil, routeProvider: { a, b in
            RouteResult(path: [a, b], km: 100, mode: .foot)
        }, notificationsEnabled: false)
        store.clock = { self.now }
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        return store
    }

    func testAStudySessionPlaysOneCuePerAction() async {
        let store = makeStore()
        var heard = await cue(store) { await store.setDestination(Cities.city(id: "toronto")!) }
        XCTAssertEqual(heard, .destinationSet)
        heard = await cue(store) { store.startRun(km: 5) }
        XCTAssertEqual(heard, .started)
        heard = await cue(store) { store.setActiveStudyGoal("Chapter 4", for: store.state.activeRun!.id) }
        XCTAssertNil(heard, "Typing a goal is silent")
        now += 60
        heard = await cue(store) { store.pauseRun() }
        XCTAssertEqual(heard, .paused)
        heard = await cue(store) { store.extendBreak() }
        XCTAssertNil(heard)
        heard = await cue(store) { store.resumeRun() }
        XCTAssertEqual(heard, .resumed)
        now += 60
        heard = await cue(store) { store.finishRun(completed: false) }
        XCTAssertEqual(heard, .endedEarly, "Ending early never feels like a celebration")
        heard = await cue(store) { store.finishedRunID = nil }
        XCTAssertNil(heard, "Closing the summary is silent")
    }

    func testCompletingARunFeelsLikeSuccess() async {
        let store = makeStore()
        await store.setDestination(Cities.city(id: "toronto")!)
        store.startRun(km: 5)
        now += 1_800
        let heard = await cue(store) { store.tick() }
        XCTAssertEqual(heard, .completed)
    }

    func testLoadingAnotherAccountIsSilent() {
        var old = HapticMoment(), new = HapticMoment()
        old.account = UUID(); new.account = UUID()
        new.runID = UUID(); new.legID = UUID(); new.rides = 4
        XCTAssertNil(HapticMoment.cue(from: old, to: new))
    }
}
