import FamilyControls
import Observation
import XCTest
@testable import Roam

/// Behaves as Apple documents Screen Time: the status starts empty at every launch and is only
/// filled in by a successful request, while apps blocked earlier stay blocked between launches.
@MainActor
private final class FakeScreenTime: ScreenTimeAccess {
    var isApproved = false { didSet { onChange?() } }
    var onChange: (() -> Void)?
    var requests = 0
    var blockedUntil: Date?
    var blockFails = false
    private var answer: CheckedContinuation<Void, Error>?

    func requestAccess() async throws {
        requests += 1
        try await withCheckedThrowingContinuation { answer = $0 }
    }
    func approve() { isApproved = true; answer?.resume(); answer = nil }
    func refuse(_ error: FamilyControlsError = .authorizationCanceled) { answer?.resume(throwing: error); answer = nil }
    func block(_ selection: FamilyActivitySelection, until end: Date) throws {
        if blockFails { throw FamilyControlsError.unavailable }
        blockedUntil = end
    }
    func unblock() { blockedUntil = nil }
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
    private func launch(chosen: Bool = true) -> AppBlocker {
        let blocker = AppBlocker(screenTime: screenTime, defaults: defaults)
        if chosen { blocker.demoApps = ["Reddit"] }
        return blocker
    }

    /// Starts the launch request and waits until it is in front of the person.
    private func restore(_ blocker: AppBlocker) async throws -> Task<Void, Never> {
        let task = try XCTUnwrap(blocker.restoreAccess())
        while screenTime.requests == 0 { await Task.yield() }
        return task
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
        screenTime.blockedUntil = end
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
        screenTime.blockedUntil = runEnd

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
        screenTime.blockedUntil = end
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
        screenTime.blockedUntil = end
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
            screenTime.blockedUntil = end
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
        let soon = Date().addingTimeInterval(0.2)
        screenTime.blockedUntil = soon
        blocker.synchronize(until: soon)
        XCTAssertNotNil(screenTime.blockedUntil)
        try await Task.sleep(for: .milliseconds(300))
        screenTime.approve()
        await task.value
        XCTAssertNil(screenTime.blockedUntil)
    }

    func testRelaunchAfterARunClearsLeftovers() async throws {
        screenTime.blockedUntil = end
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
        await fulfillment(of: [updated], timeout: 1)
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

    func testSimulatorDemoStillWorks() {
        let blocker = AppBlocker(defaults: defaults)
        XCTAssertNil(blocker.restoreAccess(), "Nothing is chosen after a relaunch")
        blocker.demoAuthorized = true
        blocker.demoApps = ["Reddit"]
        XCTAssertTrue(blocker.isOn)
        XCTAssertNil(blocker.restoreAccess())
        blocker.synchronize(until: end)
        XCTAssertEqual(blocker.demoBlockingUntil, end)
        blocker.stop()
        XCTAssertNil(blocker.demoBlockingUntil)
    }
}
