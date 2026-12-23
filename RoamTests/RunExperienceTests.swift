import XCTest
@testable import Roam

@MainActor
final class RunActivityPresentationTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeRun(warp: Double = 1, backgroundedAt: Date? = nil) -> ActiveRun {
        ActiveRun(kind: .journey, startDate: start, duration: 1800, warp: warp,
                  plannedKm: 5, paceSecPerKm: 360,
                  route: [Coordinate(lat: 43.5, lon: -80.5), Coordinate(lat: 43.6, lon: -80.4)],
                  routeKm: 5, backgroundedAt: backgroundedAt)
    }

    func testNormalRunKeepsItsOriginalDeadlineWhenBackgrounded() {
        let run = makeRun(backgroundedAt: start.addingTimeInterval(300))
        let presentation = RunActivityPresentation(run: run, destination: "Toronto", strict: false)
        XCTAssertEqual(presentation.runID, run.id)
        XCTAssertEqual(presentation.state.countdown.upperBound, start.addingTimeInterval(1800))
        XCTAssertNil(presentation.state.returnBy)
        XCTAssertEqual(presentation.title, "Toward Toronto")
    }

    func testStrictModeShowsReturnDeadlineInsteadOfPromisingUncreditedFocus() {
        let run = makeRun(backgroundedAt: start.addingTimeInterval(300))
        let presentation = RunActivityPresentation(run: run, destination: "Toronto", strict: true)
        XCTAssertEqual(presentation.state.returnBy, start.addingTimeInterval(360))
        XCTAssertEqual(presentation.state.countdown.upperBound, start.addingTimeInterval(360))
    }

    func testStrictReturnDeadlineCannotExtendPastRunCompletion() {
        let run = makeRun(backgroundedAt: start.addingTimeInterval(1790))
        let presentation = RunActivityPresentation(run: run, destination: nil, strict: true)
        XCTAssertEqual(presentation.state.returnBy, run.realEndDate)
    }

    func testReturningToAppRestoresFullTimerAndWarpUsesRealDeadline() {
        let run = makeRun(warp: 60)
        let presentation = RunActivityPresentation(run: run, destination: nil, strict: true)
        XCTAssertNil(presentation.state.returnBy)
        XCTAssertEqual(presentation.state.countdown.upperBound, start.addingTimeInterval(30))
    }

    func testExploreActivityDoesNotClaimToAdvanceTowardDestination() {
        var run = makeRun()
        run.kind = .explore
        XCTAssertEqual(RunActivityPresentation(run: run, destination: "Toronto", strict: false).title, "Explore session")
    }
}

final class BlockingPreferencesTests: XCTestCase {
    func testUnconfiguredInstallDefaultsToBlocking() {
        withDefaults { defaults in XCTAssertTrue(BlockingPreferences.isEnabled(in: defaults)) }
    }

    func testExplicitOptOutSurvivesUpgrade() {
        withDefaults { defaults in
            defaults.set(false, forKey: BlockingPreferences.enabledKey)
            XCTAssertFalse(BlockingPreferences.isEnabled(in: defaults))
        }
    }

    func testSavedEnabledPreferenceSurvivesUpgrade() {
        withDefaults { defaults in
            defaults.set(true, forKey: BlockingPreferences.enabledKey)
            XCTAssertTrue(BlockingPreferences.isEnabled(in: defaults))
        }
    }

    private func withDefaults(_ body: (UserDefaults) -> Void) {
        let suite = "roam-blocking-tests-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        body(defaults)
    }
}
