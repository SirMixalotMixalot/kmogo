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

    func testPomodoroCountsDownToTheBreakThenToTheFinish() {
        store.startRun(km: 10, pomodoro: Pomodoro())
        now += 300
        XCTAssertEqual(clock.heading, "Study block 1 of 3")
        XCTAssertEqual(clock.time, 1200)
        XCTAssertEqual(clock.caption, "until your break")
        XCTAssertEqual(clock.detail, "55:00 of study time left")
        for _ in 0..<2 {
            now = run.nextBreakDate!
            store.tick()
            XCTAssertEqual(clock.caption, "of your break left")
            now += 300
            store.resumeRun()
        }
        XCTAssertEqual(clock.heading, "Last study block")
        XCTAssertEqual(clock.time, 600)
        XCTAssertEqual(clock.caption, "of study time left")
        XCTAssertNil(clock.detail)
    }

    func testTimeWarpCountsStudyTimeForBothNumbers() {
        store.state.cheats = Cheats(unlocked: true, warp: 60)
        store.startRun(km: 10, pomodoro: Pomodoro())
        now += 5
        XCTAssertEqual(clock.time ?? 0, 1200, accuracy: 0.01)
        XCTAssertEqual(run.remaining(at: now), 3300, accuracy: 0.01)
    }

    func testTimerRendering() async throws {
        store.startRun(km: 10, pomodoro: Pomodoro())
        let studying = run
        now += 25 * 60
        store.tick()
        let resting = run
        let time = now
        for look in SnapshotLook.allCases {
            try await snapshot("timer", look, size: CGSize(width: 393, height: 1000)) {
                VStack(spacing: 40) {
                    RunTimer(run: studying, now: studying.startDate + 300)
                    RunTimer(run: resting, now: time + 60)
                    RunTimer(run: resting, now: time + 400)
                }.padding().frame(maxWidth: .infinity, maxHeight: .infinity).background(.background)
            }
        }
    }
}
