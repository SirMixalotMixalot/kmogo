import SwiftUI
import XCTest
@testable import Roam

@MainActor
final class RunTimerTests: XCTestCase {
    private lazy var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var store: AppStore!

    override func setUp() async throws {
        store = AppStore(fileURL: nil, routeProvider: { a, b in RouteResult(path: [a, b], km: 100, mode: .foot) },
                         placeNamer: { _ in nil }, notificationsEnabled: false)
        store.clock = { [unowned self] in now }
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        await store.setDestination(Cities.city(id: "toronto")!)
    }

    private var run: ActiveRun { store.state.activeRun! }
    private var clock: RunClock { RunClock(run: run, now: now) }

    func testABreakCountsDownTheBreakAndLabelsTheStudyTime() {
        store.startRun(km: 5)
        now += 600
        XCTAssertEqual(clock.time, 1200)
        XCTAssertEqual(clock.caption, "of study time left")
        store.pauseRun()
        now += 60
        XCTAssertEqual(clock.time, 240)
        XCTAssertEqual(clock.heading, "Break")
        XCTAssertEqual(clock.caption, "of your break left")
        XCTAssertEqual(clock.detail, "20:00 of study time left")
        now += 240
        XCTAssertNil(clock.time, "A finished break never shows a stuck 00:00")
        XCTAssertEqual(clock.detail, "20:00 of study time left")
    }

    func testAGroupBreakStillShowsWhenTheGroupFinishes() async {
        await store.startGroupRun(store.createInvite(km: 5, startsIn: 0))
        now += 600
        store.pauseRun()
        now += 60
        XCTAssertEqual(clock.time, 240)
        XCTAssertEqual(clock.detail, "19:00 until the group finishes")
    }

    func testTimerRendering() async throws {
        store.startRun(km: 10, pomodoro: Pomodoro())
        let studying = run
        now += 25 * 60
        store.tick()
        let resting = run
        let time = now
        for look in SnapshotLook.allCases {
            try await snapshot("timer", look, size: CGSize(width: 393, height: 700)) {
                VStack(spacing: 40) {
                    RunTimer(run: studying, now: studying.startDate + 300)
                    RunTimer(run: resting, now: time + 60)
                    RunTimer(run: resting, now: time + 400)
                }.padding().frame(maxWidth: .infinity, maxHeight: .infinity).background(.background)
            }
        }
    }
}
