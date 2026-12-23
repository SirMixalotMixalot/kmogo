import FamilyControls
import Observation
import SwiftUI
import XCTest
@testable import Roam

/// Behaves as Apple documents Screen Time: the status starts empty at every launch and is only
/// filled in by a successful request, while apps blocked earlier stay blocked between launches.
@MainActor
private final class FakeScreenTime: ScreenTimeAccess {
    var isApproved = false { didSet { if announcesChanges { onChange?() } } }
    var announcesChanges = true
    private(set) var shieldCount = 0
    private(set) var startCount = 0
    var losesStops = false
    var onChange: (() -> Void)?
    var requests = 0
    var isShielded = false
    var blockFails = false
    private(set) var running: [String: Date] = [:]
    /// Ends that iOS will tell the monitor extension about, in its own process and its own time.
    private var pendingEnds: [String] = []
    private var answer: CheckedContinuation<Void, Error>?

    func requestAccess() async throws {
        requests += 1
        try await withCheckedThrowingContinuation { answer = $0 }
    }
    func approve() { isApproved = true; answer?.resume(); answer = nil }
    func refuse(_ error: FamilyControlsError = .authorizationCanceled) { answer?.resume(throwing: error); answer = nil }

    var schedules: [String: Date?] { running }
    func startSchedule(_ name: String, until end: Date) throws {
        if blockFails { throw FamilyControlsError.unavailable }
        stopSchedules([name]) // Apple doesn't say whether replacing a schedule reports its end, so assume it does.
        running[name] = end
        startCount += 1
    }
    func stopSchedules(_ names: [String]) {
        if losesStops { return }
        for name in names where running.removeValue(forKey: name) != nil { pendingEnds.append(name) }
    }
    func shield(_ selection: FamilyActivitySelection) { isShielded = true; shieldCount += 1 }
    func clearShields() { isShielded = false }

    /// What `RunMonitor` does each time iOS reports an end.
    func runMonitor() {
        for name in pendingEnds where BlockingSchedule.endUnblocks(name, scheduled: Array(running.keys)) { clearShields() }
        pendingEnds = []
    }
    /// The clock reaches the end of every schedule while Roam isn't running.
    func reachEnds() {
        for name in running.sorted(by: { $0.value < $1.value }).map(\.key) { reachEnd(of: name) }
    }
    func reachEnd(of name: String) {
        running[name] = nil
        pendingEnds.append(name)
        runMonitor()
    }
    /// When apps unblock without Roam's help, or nil if they aren't blocked.
    var blockedUntil: Date? { isShielded ? running.values.max() : nil }
    /// Apps blocked before this launch.
    func alreadyBlocking(until end: Date) {
        try? block(FamilyActivitySelection(), until: end)
        runMonitor()
        if !isShielded { shield(FamilyActivitySelection()) }
    }
}

@MainActor
final class AppBlockerAccessTests: XCTestCase {
    private let suite = "AppBlockerAccessTests"
    private var defaults: UserDefaults!
    private var screenTime: FakeScreenTime!
    private let end = Date().addingTimeInterval(1800)

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        screenTime = FakeScreenTime()
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    /// The blocker as a fresh launch finds it.
    private func launch(chosen: Bool = true, answerLimit: Duration = .seconds(20)) -> AppBlocker {
        let blocker = AppBlocker(screenTime: screenTime, defaults: defaults, answerLimit: answerLimit)
        if chosen { blocker.demoApps = ["Reddit"] }
        return blocker
    }

    /// Starts the launch request and waits until it is in front of the person.
    private func restore(_ blocker: AppBlocker) async throws -> Task<Void, Never> {
        let task = try XCTUnwrap(blocker.restoreAccess())
        while screenTime.requests == 0 { await Task.yield() }
        return task
    }

    /// A launch that already has access.
    private func approvedLaunch() async throws -> AppBlocker {
        let blocker = launch()
        let task = try await restore(blocker)
        screenTime.approve()
        await task.value
        return blocker
    }

    private func settle(until done: () -> Bool) async throws {
        for _ in 0..<2000 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done())
    }

    private func leaveAndReturn(_ blocker: AppBlocker) {
        for phase in [ScenePhase.inactive, .background, .inactive, .active] { blocker.scenePhaseChanged(to: phase) }
    }

    func testNeverAsksSomeoneWhoHasNotSetBlockingUp() {
        XCTAssertNil(launch(chosen: false).restoreAccess())
        let optedOut = launch()
        optedOut.enabled = false
        XCTAssertNil(optedOut.restoreAccess())
        XCTAssertEqual(screenTime.requests, 0)
    }

    func testRunStartedAfterARelaunchBlocksApps() async throws {
        let blocker = launch()
        XCTAssertFalse(blocker.authorized, "iOS starts without a status")
        let task = try await restore(blocker)
        XCTAssertNil(blocker.restoreAccess(), "Asks once per launch")
        screenTime.approve()
        await task.value
        XCTAssertTrue(blocker.isOn)
        blocker.synchronize(until: end)
        XCTAssertEqual(screenTime.blockedUntil, end)
        XCTAssertEqual(screenTime.requests, 1)
    }

    func testRunStartedWhileWaitingBlocksOnceAllowed() async throws {
        let blocker = launch()
        let task = try await restore(blocker)
        XCTAssertTrue(blocker.isSetUp, "Setup isn't offered again while waiting")
        blocker.synchronize(until: end)
        XCTAssertNil(screenTime.blockedUntil)
        screenTime.approve()
        await task.value
        XCTAssertEqual(screenTime.blockedUntil, end)
    }

    func testRelaunchDuringARunKeepsAppsBlockedWhileWaiting() async throws {
        screenTime.alreadyBlocking(until: end)
        let blocker = launch()
        let task = try await restore(blocker)
        blocker.synchronize(until: end)
        XCTAssertEqual(screenTime.blockedUntil, end)
        screenTime.approve()
        await task.value
        XCTAssertEqual(screenTime.blockedUntil, end)
        blocker.stop()
        XCTAssertNil(screenTime.blockedUntil)
    }

    /// A signed-in runner's journey loads a moment after launch.
    func testRelaunchKeepsASignedInRunBlockedWhileWaiting() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("state.json"), id = UUID()
        let before = AppStore(fileURL: file, notificationsEnabled: false)
        try before.useAccount(id)
        before.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        before.startExplore(route: [Cities.waterloo.coordinate, Cities.all[1].coordinate], km: 5)
        let runEnd = try XCTUnwrap(before.blockingEndDate)
        try await Task.sleep(for: .seconds(1))
        screenTime.alreadyBlocking(until: runEnd)

        let blocker = launch()
        let store = AppStore(fileURL: file, notificationsEnabled: false)
        store.appBlocker = blocker
        let task = try await restore(blocker)
        try store.useAccount(id)
        XCTAssertNotNil(store.state.activeRun)
        XCTAssertNotNil(screenTime.blockedUntil)
        screenTime.approve()
        await task.value
        XCTAssertNotNil(screenTime.blockedUntil)
        store.finishRun(completed: false)
        XCTAssertNil(screenTime.blockedUntil)
    }

    func testRefusalUnblocksAndIsNotAskedAgain() async throws {
        screenTime.alreadyBlocking(until: end)
        let blocker = launch()
        let task = try await restore(blocker)
        blocker.synchronize(until: end)
        screenTime.refuse()
        await task.value
        XCTAssertNil(screenTime.blockedUntil)
        XCTAssertFalse(blocker.isSetUp)
        XCTAssertNotNil(blocker.errorMessage)
        XCTAssertNil(launch().restoreAccess(), "The next launch doesn't ask again")
    }

    func testAFailedRequestUnblocksButIsTriedNextLaunch() async throws {
        screenTime.alreadyBlocking(until: end)
        let blocker = launch()
        let task = try await restore(blocker)
        blocker.synchronize(until: end)
        screenTime.refuse(.networkError)
        await task.value
        XCTAssertNil(screenTime.blockedUntil)
        XCTAssertTrue(blocker.enabled)
        let retry = launch().restoreAccess()
        XCTAssertNotNil(retry)
        while screenTime.requests < 2 { await Task.yield() }
        screenTime.approve()
        await retry?.value
    }

    func testAFailureWithNoRunSaysNothing() async throws {
        let blocker = launch()
        let task = try await restore(blocker)
        blocker.synchronize(until: nil)
        screenTime.refuse(.networkError)
        await task.value
        XCTAssertNil(blocker.errorMessage)
    }

    func testRunThatEndsWhileWaitingLeavesNothingBlocked() async throws {
        for finish in [{ (b: AppBlocker) in b.stop() }, { $0.synchronize(until: nil) }] {
            screenTime = FakeScreenTime()
            screenTime.alreadyBlocking(until: end)
            let blocker = launch()
            let task = try await restore(blocker)
            blocker.synchronize(until: end)
            finish(blocker)
            XCTAssertNil(screenTime.blockedUntil)
            screenTime.approve()
            await task.value
            XCTAssertNil(screenTime.blockedUntil, "A late yes doesn't block a finished run")
        }
    }

    func testRunThatRunsOutBeforeTheAnswerLeavesNothingBlocked() async throws {
        let blocker = launch()
        let task = try await restore(blocker)
        let soon = Date().addingTimeInterval(1)
        screenTime.alreadyBlocking(until: soon)
        blocker.synchronize(until: soon)
        XCTAssertNotNil(screenTime.blockedUntil)
        try await Task.sleep(for: .milliseconds(1100))
        screenTime.approve()
        await task.value
        XCTAssertNil(screenTime.blockedUntil)
    }

    func testRelaunchAfterARunClearsLeftovers() async throws {
        screenTime.alreadyBlocking(until: end)
        let blocker = launch()
        let task = try await restore(blocker)
        blocker.synchronize(until: nil)
        XCTAssertNil(screenTime.blockedUntil)
        screenTime.approve()
        await task.value
        XCTAssertNil(screenTime.blockedUntil)
    }

    func testAccessTurnedOffInSettingsUnblocksAndUpdatesTheScreen() async throws {
        let blocker = launch()
        let task = try await restore(blocker)
        screenTime.approve()
        await task.value
        blocker.synchronize(until: end)
        XCTAssertNotNil(screenTime.blockedUntil)

        let updated = expectation(description: "Screens reading isOn are told")
        withObservationTracking { _ = blocker.isOn } onChange: { updated.fulfill() }
        screenTime.isApproved = false
        await fulfillment(of: [updated], timeout: 10)
        XCTAssertFalse(blocker.isOn)
        XCTAssertNil(screenTime.blockedUntil)
    }

    func testBlockingThatCannotStartSaysSo() async throws {
        let blocker = launch()
        let task = try await restore(blocker)
        screenTime.approve()
        await task.value
        screenTime.blockFails = true
        blocker.synchronize(until: end)
        XCTAssertNil(screenTime.blockedUntil)
        XCTAssertNil(blocker.demoBlockingUntil)
        XCTAssertNotNil(blocker.errorMessage)
    }

    /// The monitor hears about a stopped schedule a moment later, once the new shields are already up.
    func testReopeningDuringARunStaysBlocked() async throws {
        screenTime.alreadyBlocking(until: end)
        let blocker = launch()
        let task = try await restore(blocker)
        blocker.synchronize(until: end)
        screenTime.runMonitor()
        XCTAssertTrue(screenTime.isShielded)
        screenTime.approve()
        await task.value
        screenTime.runMonitor()
        XCTAssertTrue(screenTime.isShielded)
        screenTime.reachEnds()
        XCTAssertFalse(screenTime.isShielded)
    }

    func testAQuickPauseAndResumeStaysBlocked() async throws {
        let blocker = launch()
        let task = try await restore(blocker)
        screenTime.approve()
        await task.value
        blocker.synchronize(until: end)
        screenTime.runMonitor()
        blocker.synchronize(until: nil)
        blocker.synchronize(until: end + 5)
        screenTime.runMonitor()
        XCTAssertTrue(screenTime.isShielded)
        screenTime.reachEnds()
        XCTAssertFalse(screenTime.isShielded)
    }

    func testReopeningKeepsTheScheduleAndBlocksOnce() async throws {
        screenTime.alreadyBlocking(until: end)
        let (starts, shields) = (screenTime.startCount, screenTime.shieldCount)
        let blocker = launch()
        let task = try await restore(blocker)
        blocker.synchronize(until: end)
        screenTime.approve()
        await task.value
        XCTAssertEqual(screenTime.startCount, starts)
        XCTAssertEqual(screenTime.shieldCount, shields + 1, "One approval arrives twice but blocks once")
    }

    /// Roam may be updated during a run that an earlier version started.
    func testTakesOverAScheduleFromAnEarlierVersion() async throws {
        try screenTime.startSchedule("roam.focus", until: end)
        screenTime.shield(FamilyActivitySelection())
        let blocker = try await approvedLaunch()
        blocker.synchronize(until: end + 60)
        screenTime.runMonitor()
        XCTAssertTrue(screenTime.isShielded)
        XCTAssertEqual(screenTime.blockedUntil, end + 60)
        screenTime.reachEnds()
        XCTAssertFalse(screenTime.isShielded)
    }

    func testAShorterRunAfterALongOneUnblocksAtItsOwnEnd() async throws {
        for losesStops in [false, true] {
            screenTime = FakeScreenTime()
            screenTime.losesStops = losesStops
            let blocker = try await approvedLaunch()
            blocker.synchronize(until: end + 7200)
            blocker.stop()
            XCTAssertFalse(screenTime.isShielded)
            blocker.synchronize(until: end)
            screenTime.runMonitor()
            XCTAssertTrue(screenTime.isShielded)
            screenTime.reachEnd(of: try XCTUnwrap(screenTime.running.keys.max()))
            XCTAssertFalse(screenTime.isShielded, "Even if iOS never stopped the older schedule")
        }
    }

    func testAnEarlyEndOfTheCurrentScheduleStillUnblocks() async throws {
        let blocker = try await approvedLaunch()
        blocker.synchronize(until: end)
        screenTime.reachEnds()
        XCTAssertFalse(screenTime.isShielded)
    }

    func testAScheduleThatCannotBeReplacedUnblocks() async throws {
        screenTime.alreadyBlocking(until: end)
        let blocker = try await approvedLaunch()
        screenTime.blockFails = true
        blocker.synchronize(until: end + 60)
        XCTAssertFalse(screenTime.isShielded)
        XCTAssertFalse(try XCTUnwrap(blocker.errorMessage).isEmpty)
    }

    /// How Roam recognises that a schedule already ends with the run.
    func testAppleReportsTheEndOfAScheduleUnderWay() async throws {
        for minutes in [5.0, 45, 600] {
            let end = Date().addingTimeInterval(minutes * 60)
            let schedule = DeviceScreenTime.schedule(until: end)
            try await Task.sleep(for: .milliseconds(1100))
            let reported = try XCTUnwrap(schedule.nextInterval?.end)
            XCTAssertLessThan(abs(reported.timeIntervalSince(end)), 1)
        }
    }

    func testScheduleNamesAlwaysGetNewer() {
        let now = Date()
        let first = BlockingSchedule.name(after: "roam.focus", now: now)
        let sameMoment = BlockingSchedule.name(after: first, now: now)
        let clockMovedBack = BlockingSchedule.name(after: sameMoment, now: now - 86_400)
        XCTAssertEqual(["roam.focus", first, sameMoment, clockMovedBack].sorted(), ["roam.focus", first, sameMoment, clockMovedBack])
        XCTAssertEqual(Set([first, sameMoment, clockMovedBack]).count, 3)
        XCTAssertTrue(BlockingSchedule.endUnblocks(first, scheduled: []))
        XCTAssertTrue(BlockingSchedule.endUnblocks(first, scheduled: ["roam.focus", first]))
        XCTAssertFalse(BlockingSchedule.endUnblocks(first, scheduled: [sameMoment]))
    }

    /// A signed-in runner's journey can take longer to load than iOS takes to answer.
    func testAccessBeforeTheJourneyLoadsLeavesAppsBlocked() async throws {
        screenTime.alreadyBlocking(until: end)
        let blocker = try await approvedLaunch()
        XCTAssertTrue(screenTime.isShielded)
        blocker.synchronize(until: end)
        XCTAssertTrue(screenTime.isShielded)
    }

    func testAFailedRequestIsTriedAgainOnReturningWithOneAlert() async throws {
        let blocker = launch()
        let task = try await restore(blocker)
        blocker.synchronize(until: end)
        screenTime.refuse(.networkError)
        await task.value
        XCTAssertNotNil(blocker.errorMessage)
        blocker.errorMessage = nil
        XCTAssertTrue(blocker.willAskForAccess)

        blocker.scenePhaseChanged(to: .inactive)
        blocker.scenePhaseChanged(to: .active)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(screenTime.requests, 1, "Notification Center or a closing prompt isn't a return")

        leaveAndReturn(blocker)
        try await settle { screenTime.requests == 2 }
        XCTAssertFalse(blocker.isOn, "Nothing is blocked while trying again")
        screenTime.refuse(.networkError)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(blocker.errorMessage)

        leaveAndReturn(blocker)
        try await settle { screenTime.requests == 3 }
        screenTime.approve()
        try await settle { blocker.isOn }
        XCTAssertEqual(screenTime.blockedUntil, end)
    }

    func testAFailedRequestIsTriedAgainAtStart() async throws {
        let blocker = launch()
        let task = try await restore(blocker)
        screenTime.refuse(.networkError)
        await task.value
        blocker.synchronize(until: end)
        try await settle { screenTime.requests == 2 }
        screenTime.approve()
        try await settle { screenTime.blockedUntil == end }
        XCTAssertNil(blocker.errorMessage)
    }

    func testSomeoneWhoMayHaveSeenAPromptIsNotAskedAgain() async throws {
        let blocker = launch()
        let task = try await restore(blocker)
        blocker.scenePhaseChanged(to: .inactive)
        screenTime.refuse(.authenticationMethodUnavailable)
        await task.value
        blocker.scenePhaseChanged(to: .active)
        leaveAndReturn(blocker)
        blocker.synchronize(until: end)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(screenTime.requests, 1)
    }

    func testARequestThatNeverReturnsStopsClaimingToBlock() async throws {
        screenTime.alreadyBlocking(until: end)
        let blocker = launch(answerLimit: .milliseconds(100))
        let task = try await restore(blocker)
        blocker.synchronize(until: end)
        XCTAssertTrue(blocker.isOn)
        try await settle { !blocker.isOn }
        XCTAssertFalse(screenTime.isShielded)
        XCTAssertNotNil(blocker.errorMessage)
        leaveAndReturn(blocker)
        blocker.synchronize(until: end)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(screenTime.requests, 1, "Never two requests at once")

        screenTime.approve()
        await task.value
        XCTAssertTrue(blocker.isOn)
        XCTAssertEqual(screenTime.blockedUntil, end)
        XCTAssertNil(blocker.errorMessage, "The alert is no longer true")
    }

    func testALateYesAfterTheRunBlocksNothing() async throws {
        let blocker = launch(answerLimit: .milliseconds(50))
        let task = try await restore(blocker)
        blocker.synchronize(until: end)
        try await settle { !blocker.isOn }
        blocker.stop()
        screenTime.approve()
        await task.value
        XCTAssertFalse(screenTime.isShielded)
    }

    func testACancelledLaunchPromptSaysBlockingIsOffWithoutARun() async throws {
        let blocker = launch()
        let task = try await restore(blocker)
        screenTime.refuse()
        await task.value
        XCTAssertFalse(blocker.enabled)
        XCTAssertTrue(try XCTUnwrap(blocker.errorMessage).contains("Set up app blocking"))
        blocker.errorMessage = nil
        leaveAndReturn(blocker)
        blocker.synchronize(until: end)
        XCTAssertNil(blocker.errorMessage)
        XCTAssertEqual(screenTime.requests, 1)
    }

    func testReturningNoticesAccessTurnedOffInSettings() async throws {
        let blocker = try await approvedLaunch()
        blocker.synchronize(until: end)
        screenTime.announcesChanges = false
        screenTime.isApproved = false
        XCTAssertTrue(blocker.isOn)
        leaveAndReturn(blocker)
        XCTAssertFalse(blocker.isOn)
        XCTAssertFalse(screenTime.isShielded)
        blocker.synchronize(until: end)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(screenTime.requests, 1, "Someone who turned it off isn't prompted")
    }

    func testSimulatorDemoStillWorks() {
        let blocker = AppBlocker(defaults: defaults)
        XCTAssertNil(blocker.restoreAccess(), "Nothing is chosen after a relaunch")
        blocker.demoAuthorized = true
        blocker.demoApps = ["Reddit"]
        XCTAssertTrue(blocker.isOn)
        XCTAssertNil(blocker.restoreAccess())
        blocker.synchronize(until: end)
        XCTAssertEqual(blocker.demoBlockingUntil, end)
        leaveAndReturn(blocker)
        XCTAssertEqual(blocker.demoBlockingUntil, end)
        blocker.stop()
        XCTAssertNil(blocker.demoBlockingUntil)
    }
}
