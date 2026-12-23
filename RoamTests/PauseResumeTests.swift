import XCTest
@testable import Roam

@MainActor
final class PauseResumeTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var store: AppStore!

    override func setUp() async throws {
        now = start
        store = AppStore(fileURL: nil,
                         routeProvider: { a, b in RouteResult(path: [a, b], km: 100, mode: .foot) },
                         placeNamer: { _ in nil }, notificationsEnabled: false)
        store.clock = { [unowned self] in self.now }
        store.completeOnboarding(name: "Student", home: Cities.waterloo, pace: 360)
        await store.setDestination(Cities.city(id: "toronto")!)
    }

    func testSoloBreakFreezesCreditAndCanOutlastTheOriginalDeadline() throws {
        store.startRun(km: 5)
        now += 600
        store.pauseRun()
        let paused = try XCTUnwrap(store.state.activeRun)
        let snapshot = store.progressSnapshot(userID: UUID(), at: now)
        XCTAssertNil(store.blockingEndDate)
        now += 10_000
        store.tick()
        XCTAssertNotNil(store.state.activeRun)
        XCTAssertEqual(paused.elapsed(at: now), 600)
        XCTAssertEqual(paused.distanceKm(at: now), 5.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(store.progressSnapshot(userID: snapshot.userID, at: now), snapshot)
        store.resumeRun()
        let resumed = try XCTUnwrap(store.state.activeRun)
        XCTAssertFalse(resumed.isPaused)
        XCTAssertEqual(resumed.realEndDate, start.addingTimeInterval(11_800))
        XCTAssertEqual(store.blockingEndDate, resumed.realEndDate)
        now += 1200
        store.tick()
        XCTAssertNil(store.state.activeRun)
        XCTAssertEqual(store.state.runs.first?.duration, 1800)
        XCTAssertEqual(store.state.runs.first?.distanceKm, 5)
    }

    func testRepeatedPausesAndDuplicateButtonActionsDoNotDoubleCount() throws {
        store.startRun(km: 5)
        now += 100
        store.pauseRun()
        store.pauseRun()
        now += 200
        store.resumeRun()
        store.resumeRun()
        now += 100
        store.pauseRun()
        now += 300
        store.resumeRun()
        let run = try XCTUnwrap(store.state.activeRun)
        XCTAssertEqual(run.totalPausedDuration, 500)
        XCTAssertEqual(run.elapsed(at: now), 200)
        XCTAssertEqual(run.realEndDate, start.addingTimeInterval(2300))
    }

    func testEndingWhilePausedCreditsOnlyTheStudyBeforeTheBreak() throws {
        store.startRun(km: 5)
        now += 600
        store.pauseRun()
        now += 3600
        store.finishRun(completed: false)
        let record = try XCTUnwrap(store.state.runs.first)
        XCTAssertEqual(record.duration, 600)
        XCTAssertEqual(record.distanceKm, 5.0 / 3, accuracy: 1e-9)
        XCTAssertFalse(record.completed)
        XCTAssertNil(store.blockingEndDate)
    }

    func testLateGroupJoinAndBreakKeepSharedDeadlineButPersonalCredit() async throws {
        let invite = GroupInvite(host: "Friend", start: start - 600, km: 5, paceSecPerKm: 360)
        await store.startGroupRun(invite)
        now += 300
        store.pauseRun()
        now += 300
        let paused = try XCTUnwrap(store.state.activeRun)
        XCTAssertEqual(paused.remaining(at: now), 600)
        XCTAssertEqual(paused.elapsed(at: now), 300)
        store.resumeRun()
        XCTAssertEqual(store.state.activeRun?.realEndDate, invite.end)
        now = invite.end
        store.tick()
        let record = try XCTUnwrap(store.state.runs.first)
        XCTAssertTrue(record.completed)
        XCTAssertEqual(record.duration, 900)
        XCTAssertEqual(record.distanceKm, 2.5, accuracy: 1e-9)
    }

    func testGroupFinishesWhilePausedWithoutCreditingTheBreak() async throws {
        let invite = GroupInvite(host: "Friend", start: start, km: 5, paceSecPerKm: 360)
        await store.startGroupRun(invite)
        now += 600
        store.pauseRun()
        now += 3600
        store.tick()
        XCTAssertNil(store.state.activeRun)
        let record = try XCTUnwrap(store.state.runs.first)
        XCTAssertEqual(record.duration, 600)
        XCTAssertEqual(record.distanceKm, 5.0 / 3, accuracy: 1e-9)
        XCTAssertTrue(record.completed)
    }

    func testResumeAfterGroupDeadlineFinishesInsteadOfExtendingIt() async throws {
        let invite = GroupInvite(host: "Friend", start: start, km: 5, paceSecPerKm: 360)
        await store.startGroupRun(invite)
        now += 300
        store.pauseRun()
        now = invite.end + 30
        store.resumeRun()
        XCTAssertNil(store.state.activeRun)
        XCTAssertEqual(store.state.runs.first?.duration, 300)
    }

    func testStrictModeAllowsAnExplicitBreakButStillChecksUnpausedBackgrounding() throws {
        store.updateProfile { $0.strictMode = true }
        store.startRun(km: 5)
        now += 300
        store.pauseRun()
        store.appDidBackground()
        now += 900
        store.appDidBecomeActive()
        XCTAssertTrue(try XCTUnwrap(store.state.activeRun).isPaused)
        XCTAssertEqual(store.state.activeRun?.distractions, 0)
        store.resumeRun()
        now += 300
        store.appDidBackground()
        now += 61
        store.appDidBecomeActive()
        let record = try XCTUnwrap(store.state.runs.first)
        XCTAssertFalse(record.completed)
        XCTAssertEqual(record.duration, 600)
        XCTAssertEqual(record.distractions, 1)
    }

    func testPausedSessionSurvivesRelaunchAndResumesWithCorrectCredit() throws {
        store.startRun(km: 5)
        now += 600
        store.pauseRun()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("roam-paused-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try JSONEncoder().encode(store.state).write(to: url)
        now += 3600
        let restored = AppStore(fileURL: url, notificationsEnabled: false)
        restored.clock = { [unowned self] in self.now }
        restored.appDidBecomeActive()
        XCTAssertTrue(try XCTUnwrap(restored.state.activeRun).isPaused)
        XCTAssertNil(restored.blockingEndDate)
        restored.resumeRun()
        XCTAssertEqual(restored.state.activeRun?.elapsed(at: now), 600)
        XCTAssertEqual(restored.state.activeRun?.realEndDate, start.addingTimeInterval(5400))
    }

    func testABreakLastsFiveMinutesThenWaitsWithoutLoggingStudyTime() throws {
        store.startRun(km: 5)
        now += 600
        store.pauseRun()
        XCTAssertEqual(store.state.activeRun?.breakEndsAt, now + 300)
        now += 900
        store.tick()
        store.appDidBecomeActive()
        let run = try XCTUnwrap(store.state.activeRun)
        XCTAssertTrue(run.isPaused, "The run waits for the person instead of resuming by itself")
        XCTAssertEqual(run.elapsed(at: now), 600)
    }

    func testExtendingABreakAddsFiveMinutesFromNowWhenItAlreadyRanOut() throws {
        store.startRun(km: 5)
        now += 600
        store.pauseRun()
        let paused = now
        store.extendBreak()
        XCTAssertEqual(store.state.activeRun?.breakEndsAt, paused + 600)
        now = paused + 1000
        store.extendBreak()
        XCTAssertEqual(store.state.activeRun?.breakEndsAt, now + 300)
        store.resumeRun()
        XCTAssertNil(store.state.activeRun?.breakEndsAt)
        XCTAssertEqual(store.state.activeRun?.totalPausedDuration, 1000)
        now += 60
        store.pauseRun()
        XCTAssertEqual(store.state.activeRun?.breakEndsAt, now + 300, "The next break starts at five minutes again")
    }

    func testAGroupBreakNeverRunsPastTheGroupFinish() throws {
        store.startRun(km: 5)
        var run = try XCTUnwrap(store.state.activeRun)
        let group = GroupInvite(host: "Friend", start: now, km: 5, paceSecPerKm: 360)
        run.group = group
        run.pausedAt = group.end.addingTimeInterval(-600)
        XCTAssertEqual(run.breakEndsAt, group.end.addingTimeInterval(-300))
        XCTAssertTrue(run.canExtendBreak)
        run.pausedAt = group.end.addingTimeInterval(-120)
        XCTAssertEqual(run.breakEndsAt, group.end)
        XCTAssertFalse(run.canExtendBreak, "More break time can't help when the group is about to finish")
    }

    func testExtendingDoesNothingWhileStudying() {
        store.startRun(km: 5)
        let run = store.state.activeRun
        store.extendBreak()
        XCTAssertEqual(store.state.activeRun, run)
    }

    func testLegacyActiveRunDecodesWithoutPauseFields() throws {
        store.startRun(km: 5)
        let data = try JSONEncoder().encode(store.state.activeRun!)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "pausedAt")
        json.removeValue(forKey: "pausedDuration")
        let run = try JSONDecoder().decode(ActiveRun.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertFalse(run.isPaused)
        XCTAssertEqual(run.totalPausedDuration, 0)
        XCTAssertEqual(run.elapsed(at: start + 600), 600)
    }

    func testWarpSubtractsWallClockBreaksBeforeScalingStudyTime() throws {
        store.redeem(code: "ROAMFAST")
        store.startRun(km: 5)
        now += 10
        store.pauseRun()
        now += 20
        store.resumeRun()
        XCTAssertEqual(store.state.activeRun?.elapsed(at: now), 600)
        XCTAssertEqual(store.state.activeRun?.realEndDate, start.addingTimeInterval(50))
        now += 20
        store.tick()
        XCTAssertEqual(store.state.runs.first?.duration, 1800)
    }
}

@MainActor
final class PausedRunActivityTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeRun() -> ActiveRun {
        ActiveRun(kind: .journey, startDate: start, duration: 1800, plannedKm: 5,
                  paceSecPerKm: 360,
                  route: [Coordinate(lat: 43.5, lon: -80.5), Coordinate(lat: 43.6, lon: -80.4)],
                  routeKm: 5)
    }

    func testPausedSoloActivityFreezesCountdownAndProgressWithoutStrictWarning() {
        var run = makeRun()
        run.pausedAt = start + 600
        let state = RunActivityPresentation(run: run, destination: nil, strict: true).state
        XCTAssertTrue(state.isPausedSolo)
        XCTAssertEqual(state.countdownPauseTime, run.pausedAt)
        XCTAssertEqual(state.pausedFraction ?? -1, 1.0 / 3, accuracy: 1e-9)
        XCTAssertNil(state.returnBy)
        XCTAssertEqual(state.breakEndsAt, start + 900)
        XCTAssertEqual(state.staleDate, start + 900)
        XCTAssertNil(state.displayedOutcome(isStale: true), "An overdue break is not a finished run")
    }

    func testPausedGroupKeepsDeadlineCountdownButFreezesPersonalProgress() {
        var run = makeRun()
        run.group = GroupInvite(host: "Friend", start: start, km: 5, paceSecPerKm: 360)
        run.pausedAt = start + 600
        let state = RunActivityPresentation(run: run, destination: nil, strict: true).state
        XCTAssertTrue(state.isPaused)
        XCTAssertFalse(state.isPausedSolo)
        XCTAssertNil(state.countdownPauseTime)
        XCTAssertEqual(state.countdown.upperBound, run.group?.end)
        XCTAssertEqual(state.pausedFraction ?? -1, 1.0 / 3, accuracy: 1e-9)
    }

    func testResumedActivityProgressExcludesPastBreaks() {
        var run = makeRun()
        run.pausedDuration = 300
        let state = RunActivityPresentation(run: run, destination: nil, strict: false).state
        XCTAssertEqual(state.progressInterval.lowerBound, start + 300)
        XCTAssertEqual(state.progressInterval.upperBound, start + 2100)
        XCTAssertEqual(state.countdown.upperBound, start + 2100)
        XCTAssertNil(state.countdownPauseTime)
    }

    func testLegacyActivityStateDecodesWithRunningDefaults() throws {
        let original = RunActivityAttributes.ContentState(startedAt: start, endsAt: start + 1800, returnBy: nil)
        let restored = try JSONDecoder().decode(RunActivityAttributes.ContentState.self,
                                                from: JSONEncoder().encode(original))
        XCTAssertFalse(restored.isPaused)
        XCTAssertEqual(restored.progressInterval, start...(start + 1800))
    }
}
