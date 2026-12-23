import XCTest
import SwiftUI
@testable import Roam

@MainActor
final class RunActivityFinishTests: XCTestCase {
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

    private func activeState() throws -> RunActivityAttributes.ContentState {
        RunActivityPresentation(run: try XCTUnwrap(store.state.activeRun), destination: "Toronto", strict: false).state
    }

    func testDeadlineReplacesRunningProgressWithSuccessfulOutcome() throws {
        store.startRun(km: 5)
        let state = try activeState()
        XCTAssertNil(state.displayedOutcome(isStale: false))
        XCTAssertEqual(state.staleDate, start + 1800)
        XCTAssertEqual(state.displayedOutcome(isStale: true), .completed)
        XCTAssertEqual(state.displayedOutcome(isStale: true)?.symbol, "checkmark.circle.fill")
        XCTAssertNil(state.finalSummary) // Never present the planned distance as a confirmed result.
    }

    func testPausedSoloNeverCelebratesTheOldDeadline() throws {
        store.startRun(km: 5)
        now += 600
        store.pauseRun()
        let state = try activeState()
        XCTAssertEqual(state.staleDate, now + 300) // Only the break reminder changes.
        XCTAssertNil(state.displayedOutcome(isStale: true))
        now += 3600
        store.tick()
        XCTAssertNil(store.runActivityCompletion)
        XCTAssertNotNil(store.state.activeRun)
    }

    func testPausedGroupCelebratesSharedFinishWithoutClaimingFullPersonalCredit() async throws {
        let invite = GroupInvite(host: "Friend", start: start, km: 5, paceSecPerKm: 360)
        await store.startGroupRun(invite)
        now += 600
        store.pauseRun()
        let state = try activeState()
        XCTAssertEqual(state.staleDate, invite.end)
        XCTAssertEqual(state.displayedOutcome(isStale: true), .completed)
        XCTAssertEqual(state.displayedOutcome(isStale: true)?.title(isGroup: true), "Group run complete!")
        now = invite.end
        store.tick()
        let final = try XCTUnwrap(store.runActivityCompletion)
        XCTAssertEqual(final.state.finalSummary, "10 min logged · 1.67 virtual km")
        XCTAssertEqual(final.state.outcome, .completed)
    }

    func testStrictTimeoutIsAnEndRatherThanASuccessBadge() throws {
        store.startRun(km: 5)
        now += 300
        store.appDidBackground()
        let run = try XCTUnwrap(store.state.activeRun)
        let state = RunActivityPresentation(run: run, destination: nil, strict: true).state
        XCTAssertEqual(state.staleDate, start + 360)
        XCTAssertNil(state.displayedOutcome(isStale: false))
        XCTAssertEqual(state.displayedOutcome(isStale: true), .endedEarly)
        XCTAssertEqual(state.displayedOutcome(isStale: true)?.compactTitle, "Ended")
    }

    func testStrictDeadlineClampedToTheActualFinishCanCelebrate() throws {
        store.startRun(km: 5)
        now += 1790
        store.appDidBackground()
        let state = RunActivityPresentation(run: try XCTUnwrap(store.state.activeRun), destination: nil, strict: true).state
        XCTAssertEqual(state.returnBy, state.endsAt)
        XCTAssertEqual(state.displayedOutcome(isStale: true), .completed)
    }

    func testRecordedFinishHasMatchingIdentityActualSummaryAndFinalState() throws {
        store.startRun(km: 5)
        let runID = try XCTUnwrap(store.state.activeRun).id
        now += 1800
        store.tick()
        let final = try XCTUnwrap(store.runActivityCompletion)
        XCTAssertEqual(final.runID, runID)
        XCTAssertEqual(final.state.displayedOutcome(isStale: false), .completed)
        XCTAssertEqual(final.state.finalSummary, "30 min logged · 5.00 virtual km")
        XCTAssertNil(final.state.staleDate)
        XCTAssertEqual(final.dismissAt, now + 300)
    }

    func testRetentionUsesWallClockFinishAfterBreaks() throws {
        store.startRun(km: 5)
        now += 600
        store.pauseRun()
        now += 300
        store.resumeRun()
        now += 1200
        store.tick()
        let final = try XCTUnwrap(store.runActivityCompletion)
        XCTAssertEqual(final.state.finalSummary, "30 min logged · 5.00 virtual km")
        XCTAssertEqual(final.dismissAt, start + 2400)
        XCTAssertEqual(store.state.runs.first?.endDate, start + 1800) // Logged-time date is deliberately different.
    }

    func testRetentionUsesWallClockFinishWithTimeWarp() throws {
        store.redeem(code: "ROAMFAST")
        store.startRun(km: 5)
        now += 30
        store.tick()
        let final = try XCTUnwrap(store.runActivityCompletion)
        XCTAssertEqual(final.state.outcome, .completed)
        XCTAssertEqual(final.dismissAt, start + 330)
        XCTAssertEqual(store.state.runs.first?.duration, 1800)
    }

    func testEndingEarlyKeepsNeutralOutcomeAndOnlyEarnedDistance() throws {
        store.startRun(km: 5)
        now += 600
        store.finishRun(completed: false)
        let final = try XCTUnwrap(store.runActivityCompletion)
        XCTAssertEqual(final.state.displayedOutcome(isStale: false), .endedEarly)
        XCTAssertEqual(final.state.finalSummary, "10 min logged · 1.67 virtual km")
    }

    func testStrictFailureIsNotPromotedToCompletionOnReturn() throws {
        store.updateProfile { $0.strictMode = true }
        store.startRun(km: 5)
        now += 100
        store.appDidBackground()
        now += 200
        store.appDidBecomeActive()
        XCTAssertEqual(store.runActivityCompletion?.state.outcome, .endedEarly)
        XCTAssertEqual(store.state.runs.first?.duration, 100)
    }

    func testStartingAgainClearsPreviousFinish() {
        store.startRun(km: 5)
        now += 1800
        store.tick()
        XCTAssertNotNil(store.runActivityCompletion)
        store.startRun(km: 1)
        XCTAssertNil(store.runActivityCompletion)
    }

    func testResetAndAccountSwitchClearPreviousFinish() throws {
        store.startRun(km: 5)
        now += 1800
        store.tick()
        XCTAssertNotNil(store.runActivityCompletion)
        try store.useAccount(UUID())
        XCTAssertNil(store.runActivityCompletion)
        store.completeOnboarding(name: "Next", home: Cities.waterloo, pace: 360)
        store.startExplore(route: [Cities.waterloo.coordinate, Coordinate(lat: 43.5, lon: -80.4)], km: 1)
        now += 360
        store.tick()
        XCTAssertNotNil(store.runActivityCompletion)
        store.resetProgress()
        XCTAssertNil(store.runActivityCompletion)
    }

    func testFinalContentDoesNotExposeThePrivateStudyGoal() throws {
        store.startRun(km: 5, studyGoal: "Private assignment title")
        now += 1800
        store.tick()
        let final = try XCTUnwrap(store.runActivityCompletion)
        let json = String(decoding: try JSONEncoder().encode(final.state), as: UTF8.self)
        XCTAssertFalse(json.contains("Private assignment"))
        XCTAssertLessThan(json.utf8.count, 4096)
    }

    func testOlderActivityContentRemainsDecodable() throws {
        let json = "{\"startedAt\":0,\"endsAt\":1800}"
        let state = try JSONDecoder().decode(RunActivityAttributes.ContentState.self, from: Data(json.utf8))
        XCTAssertNil(state.outcome)
        XCTAssertNil(state.finalSummary)
        XCTAssertNil(state.displayedOutcome(isStale: false))
        XCTAssertEqual(state.displayedOutcome(isStale: true), .completed)
    }

    func testRenderedFinishCardsFitTheLockScreenHeight() throws {
        for group in [false, true] {
            let view = RunActivityFinishView(outcome: .completed, isGroup: group,
                summary: "25 min logged · 4.17 virtual km")
                .padding(16).frame(width: 390).foregroundStyle(.white)
                .background(Color(red: 0.05, green: 0.06, blue: 0.09))
                .environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.uiImage)
            XCTAssertLessThanOrEqual(image.size.height, 160)
            let attachment = XCTAttachment(image: image)
            attachment.name = group ? "live-activity-group-complete" : "live-activity-run-complete"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
