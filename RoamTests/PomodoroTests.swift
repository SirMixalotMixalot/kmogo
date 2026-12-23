import XCTest
@testable import Roam

@MainActor
final class PomodoroTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private lazy var now = start
    private var store: AppStore!

    /// A 60-minute run (10 km at 6:00/km): 25 study, 5 break, 25 study, 5 break, 10 study.
    override func setUp() async throws {
        store = AppStore(fileURL: nil, routeProvider: { a, b in
            RouteResult(path: [a, b], km: 100, mode: .foot)
        }, notificationsEnabled: false)
        store.clock = { [unowned self] in now }
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        await store.setDestination(Cities.city(id: "toronto")!)
    }

    private var run: ActiveRun { store.state.activeRun! }
    private func minutes(_ value: Double) -> TimeInterval { value * 60 }
    private func activity(strict: Bool = false) -> RunActivityAttributes.ContentState {
        RunActivityPresentation(run: run, destination: nil, strict: strict).state
    }

    func testBreaksOnlyHappenWhenStudyingFollowsThem() {
        let plan = Pomodoro()
        XCTAssertEqual(plan.breaks(in: minutes(20)), 0)
        XCTAssertEqual(plan.breaks(in: minutes(25)), 0)
        XCTAssertEqual(plan.breaks(in: minutes(26)), 0)
        XCTAssertEqual(plan.breaks(in: minutes(30)), 1)
        XCTAssertEqual(plan.breaks(in: minutes(50)), 1)
        XCTAssertEqual(plan.breaks(in: minutes(60)), 2)
        XCTAssertEqual(Pomodoro(workMinutes: 50, breakMinutes: 10).breaks(in: minutes(120)), 2)
    }

    func testAWholeSessionCreditsStudyingAndNeverBreaks() throws {
        store.startRun(km: 10, pomodoro: Pomodoro())
        XCTAssertEqual(run.plannedBreaks, 2)
        XCTAssertEqual(store.blockingEndDate, start + minutes(25), "Apps unlock for the break")
        now += minutes(25)
        store.tick()
        XCTAssertTrue(run.isPaused)
        XCTAssertTrue(run.isOnScheduledBreak)
        XCTAssertNil(store.blockingEndDate)
        XCTAssertEqual(run.breakEndsAt, start + minutes(30))
        now += minutes(8) // Three minutes longer than planned.
        store.tick()
        XCTAssertTrue(run.isPaused, "Studying waits for a tap")
        XCTAssertEqual(run.elapsed(at: now), minutes(25))
        store.resumeRun()
        XCTAssertEqual(run.nextBreakDate, now + minutes(25))
        now += minutes(25)
        store.tick()
        XCTAssertEqual(run.breaksTaken, 2)
        now += minutes(5)
        store.resumeRun()
        XCTAssertNil(run.nextBreakDate, "The last block runs to the finish")
        now += minutes(10)
        store.tick()
        let record = try XCTUnwrap(store.state.runs.first)
        XCTAssertTrue(record.completed)
        XCTAssertEqual(record.duration, minutes(60))
        XCTAssertEqual(record.distanceKm, 10, accuracy: 1e-9)
        XCTAssertEqual(record.pomodoro, Pomodoro())
        XCTAssertEqual(record.breaksTaken, 2)
    }

    func testOpeningRoamHoursLaterCreditsOnlyTheFirstBlock() throws {
        store.startRun(km: 10, pomodoro: Pomodoro())
        now += minutes(5)
        store.appDidBackground()
        now += minutes(300)
        XCTAssertEqual(run.elapsed(at: now), minutes(25), "Even before Roam notices the break")
        store.appDidBecomeActive()
        XCTAssertTrue(run.isPaused)
        XCTAssertEqual(run.pausedAt, start + minutes(25))
        XCTAssertEqual(run.elapsed(at: now), minutes(25))
        store.finishRun(completed: false)
        XCTAssertEqual(store.state.runs.first?.duration, minutes(25))
    }

    func testAPauseInsideABlockDoesNotUseUpItsBreak() {
        store.startRun(km: 10, pomodoro: Pomodoro(workMinutes: 25, breakMinutes: 10))
        now += minutes(10)
        store.pauseRun()
        XCTAssertFalse(run.isOnScheduledBreak)
        XCTAssertEqual(run.breakEndsAt, now + minutes(5))
        now += minutes(7)
        store.resumeRun()
        XCTAssertEqual(run.nextBreakDate, now + minutes(15))
        now += minutes(15)
        store.tick()
        XCTAssertTrue(run.isOnScheduledBreak)
        XCTAssertEqual(run.breakEndsAt, now + minutes(10))
        XCTAssertEqual(run.elapsed(at: now), minutes(25))
    }

    func testStrictModeAllowsLeavingJustBeforeABreakButNotEarlier() {
        store.updateProfile { $0.strictMode = true }
        store.startRun(km: 10, pomodoro: Pomodoro())
        now += minutes(25) - 30
        store.appDidBackground()
        XCTAssertNil(activity(strict: true).returnBy)
        now += minutes(20)
        store.appDidBecomeActive()
        XCTAssertEqual(store.state.activeRun?.isOnScheduledBreak, true)
        store.resumeRun()
        now += minutes(5)
        store.appDidBackground()
        now += minutes(3)
        store.appDidBecomeActive()
        XCTAssertNil(store.state.activeRun, "Leaving mid-block still ends a strict run")
        XCTAssertEqual(store.state.runs.first?.duration, minutes(30))
    }

    func testPausingInTheLastMinuteOfABlockIsItsBreak() throws {
        store.startRun(km: 10, pomodoro: Pomodoro())
        now += minutes(25) - 10
        store.pauseRun()
        XCTAssertEqual(run.breaksTaken, 1)
        XCTAssertTrue(run.isOnScheduledBreak)
        XCTAssertEqual(run.breakEndsAt, now + minutes(5))
        XCTAssertTrue(store.hapticMoment.breakJustStarted)
        now += minutes(5)
        store.resumeRun()
        XCTAssertEqual(run.nextBreakDate, now + minutes(25) + 10, "No second break ten seconds later")
        store.pauseRun()
        XCTAssertFalse(run.isOnScheduledBreak, "Pausing again is an ordinary break")
        store.resumeRun()
        now += minutes(25) + 10
        store.tick()
        XCTAssertEqual(run.breaksTaken, 2)
        XCTAssertEqual(run.elapsed(at: now), minutes(50))
        store.resumeRun()
        now += minutes(10)
        store.tick()
        XCTAssertEqual(try XCTUnwrap(store.state.runs.first).duration, minutes(60), accuracy: 0.001)
    }

    func testOnlyABreakThatJustStartedGetsTheStrongCue() {
        let studying = HapticMoment(runID: UUID())
        var onBreak = studying
        onBreak.isPaused = true
        XCTAssertEqual(HapticMoment.cue(from: studying, to: onBreak), .paused)
        onBreak.breakJustStarted = true
        XCTAssertEqual(HapticMoment.cue(from: studying, to: onBreak), .breakStarted)
        store.startRun(km: 10, pomodoro: Pomodoro())
        now += minutes(45)
        store.tick()
        XCTAssertTrue(run.isOnScheduledBreak)
        XCTAssertFalse(store.hapticMoment.breakJustStarted, "The break began twenty minutes ago")
    }

    func testLeavingEndsAStrictRunOnlyWhenNothingElseComesFirst() {
        store.startRun(km: 10, pomodoro: Pomodoro())
        XCTAssertFalse(store.leavingEndsRun(run, leftAt: start + minutes(5)), "Strict mode is off")
        store.updateProfile { $0.strictMode = true }
        XCTAssertTrue(store.leavingEndsRun(run, leftAt: start + minutes(5)))
        XCTAssertFalse(store.leavingEndsRun(run, leftAt: start + minutes(24.5)), "The break starts first")
        var last = run
        last.pomodoro = nil
        XCTAssertFalse(store.leavingEndsRun(last, leftAt: start + minutes(59.5)), "The run finishes first")
    }

    func testLiveActivityShowsTheBlockAndNeverCelebratesABreak() {
        store.startRun(km: 10, pomodoro: Pomodoro())
        var state = activity()
        XCTAssertEqual(state.countdown.upperBound, start + minutes(25))
        XCTAssertEqual(state.staleDate, start + minutes(25))
        XCTAssertNil(state.displayedOutcome(isStale: true))
        XCTAssertNil(state.heldFraction(isStale: false))
        XCTAssertEqual(state.heldFraction(isStale: true) ?? 0, 25.0 / 60, accuracy: 1e-9)
        for _ in 0..<2 {
            now = run.nextBreakDate!
            store.tick()
            XCTAssertEqual(activity().staleDate, now + minutes(5))
            now += minutes(5)
            store.resumeRun()
        }
        state = activity()
        XCTAssertNil(state.breakStartsAt)
        XCTAssertEqual(state.countdown.upperBound, now + minutes(10))
        XCTAssertEqual(state.displayedOutcome(isStale: true), .completed)
    }

    func testOlderRunsAndActivitiesStillDecode() throws {
        store.startRun(km: 10)
        XCTAssertNil(run.nextBreakDate)
        let saved = try JSONDecoder().decode(ActiveRun.self, from: JSONEncoder().encode(run))
        XCTAssertNil(saved.pomodoro)
        let old = Data(#"{"startedAt":0,"endsAt":100}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(RunActivityAttributes.ContentState.self, from: old).breakStartsAt)
    }
}
