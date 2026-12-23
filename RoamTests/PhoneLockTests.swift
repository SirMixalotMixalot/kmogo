import XCTest
@testable import Roam

@MainActor
final class PhoneLockTests: XCTestCase {
    private lazy var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var store: AppStore!

    override func setUp() async throws {
        store = AppStore(fileURL: nil, routeProvider: { a, b in RouteResult(path: [a, b], km: 100, mode: .foot) },
                         placeNamer: { _ in nil }, notificationsEnabled: false)
        store.clock = { [unowned self] in now }
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        await store.setDestination(Cities.city(id: "toronto")!)
        store.updateProfile { $0.strictMode = true }
        store.startRun(km: 5)
        now += 300
        store.appDidBackground()
    }

    func testAStrictRunSurvivesALockedPhone() throws {
        now += 10
        store.phoneDidLock()
        let run = try XCTUnwrap(store.state.activeRun)
        XCTAssertEqual(run.distractions, 0)
        XCTAssertNil(RunActivityPresentation(run: run, destination: nil, strict: true).state.returnBy)
        now += 900
        store.appDidBecomeActive()
        XCTAssertEqual(store.state.activeRun?.elapsed(at: now), 1210)
        XCTAssertNil(store.state.activeRun?.lockedAt)

        // Unlocking brings Roam back, so leaving afterwards is a new absence.
        store.appDidBackground()
        now += 90
        store.appDidBecomeActive()
        XCTAssertNil(store.state.activeRun)
        XCTAssertEqual(store.state.runs.first?.endedByStrictMode, true)
        XCTAssertEqual(store.state.runs.first?.distractions, 1)
    }

    func testARunCanFinishWhileLocked() throws {
        now += 10
        store.phoneDidLock()
        now += 3600
        store.appDidBecomeActive()
        let record = try XCTUnwrap(store.state.runs.first)
        XCTAssertTrue(record.completed)
        XCTAssertEqual(record.distractions, 0)
    }

    func testWithoutASignalTheMinuteStillApplies() {
        now += 59
        store.appDidBecomeActive()
        XCTAssertNotNil(store.state.activeRun)
        XCTAssertEqual(store.state.activeRun?.distractions, 1)
        store.appDidBackground()
        now += 61
        store.appDidBecomeActive()
        XCTAssertNil(store.state.activeRun)
    }

    func testALateOrStraySignalChangesNothing() {
        now += 61
        store.phoneDidLock()
        XCTAssertNil(store.state.activeRun?.lockedAt)
        store.appDidBecomeActive()
        XCTAssertNil(store.state.activeRun)
        store.phoneDidLock()
        store.startRun(km: 5)
        store.phoneDidLock()
        XCTAssertNil(store.state.activeRun?.lockedAt, "Roam is on screen")
    }

    func testALockSurvivesARelaunch() throws {
        now += 10
        store.phoneDidLock()
        let saved = try JSONDecoder().decode(ActiveRun.self, from: JSONEncoder().encode(store.state.activeRun))
        XCTAssertNotNil(saved.lockedAt)
    }

    func testWatchingStopsAtTheLockOrWhenTimeIsUp() async {
        var checks = 0
        let locked = await PhoneLockWatcher.locks(isLocked: { checks += 1; return checks == 4 }, every: .milliseconds(1))
        XCTAssertTrue(locked)
        XCTAssertEqual(checks, 4)
        let never = await PhoneLockWatcher.locks(isLocked: { false }, checks: 5, every: .milliseconds(1))
        XCTAssertFalse(never)
        let returned = Task { await PhoneLockWatcher.locks(isLocked: { Task.isCancelled }, every: .milliseconds(20)) }
        returned.cancel()
        let result = await returned.value
        XCTAssertFalse(result, "Coming back is not a lock")
    }
}
