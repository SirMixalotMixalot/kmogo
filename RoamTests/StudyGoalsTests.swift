import SwiftUI
import XCTest
@testable import Roam

@MainActor
final class StudyGoalsTests: XCTestCase {
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var store: AppStore!

    override func setUp() async throws {
        store = AppStore(fileURL: nil,
                         routeProvider: { a, b in RouteResult(path: [a, b], km: 100, mode: .foot) },
                         placeNamer: { _ in nil }, notificationsEnabled: false)
        store.clock = { [unowned self] in self.now }
        store.completeOnboarding(name: "Student", home: Cities.waterloo, pace: 360)
        await store.setDestination(Cities.city(id: "toronto")!)
    }

    func testGoalAndReflectionSurvivePersistenceWithoutChangingCredit() throws {
        store.startRun(km: 5, studyGoal: "  Finish questions 1–3 \n")
        now += 600
        store.finishRun(completed: false)
        let original = try XCTUnwrap(store.state.runs.first)
        XCTAssertEqual(original.studyGoal, "Finish questions 1–3")
        XCTAssertNil(original.goalOutcome)
        store.recordGoalOutcome(.done, for: original.id)
        let saved = try JSONDecoder().decode(GameState.self, from: JSONEncoder().encode(store.state))
        let reflected = try XCTUnwrap(saved.runs.first)
        XCTAssertEqual(reflected.goalOutcome, .done)
        XCTAssertFalse(reflected.completed) // Task completion is independent of the timer.
        XCTAssertEqual(reflected.distanceKm, original.distanceKm)
        XCTAssertEqual(reflected.coins, original.coins)
        store.recordGoalOutcome(.partly, for: original.id)
        XCTAssertEqual(store.run(id: original.id)?.goalOutcome, .partly)
        store.recordGoalOutcome(.notYet, for: original.id)
        XCTAssertEqual(store.run(id: original.id)?.goalOutcome, .notYet)
    }

    func testLegacyRunsAndActiveSessionsDecodeWithoutGoalFields() throws {
        store.startRun(km: 5, studyGoal: "Read chapter 2")
        let activeData = try JSONEncoder().encode(store.state.activeRun!)
        var activeJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: activeData) as? [String: Any])
        activeJSON.removeValue(forKey: "studyGoal")
        let active = try JSONDecoder().decode(ActiveRun.self, from: JSONSerialization.data(withJSONObject: activeJSON))
        XCTAssertNil(active.studyGoal)
        now += 1800
        store.tick()
        let recordData = try JSONEncoder().encode(store.state.runs.first!)
        var recordJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: recordData) as? [String: Any])
        recordJSON.removeValue(forKey: "studyGoal")
        recordJSON.removeValue(forKey: "goalOutcome")
        let record = try JSONDecoder().decode(RunRecord.self, from: JSONSerialization.data(withJSONObject: recordJSON))
        XCTAssertNil(record.studyGoal)
        XCTAssertNil(record.goalOutcome)
        XCTAssertEqual(record.distanceKm, 5)
    }

    func testGoalsRemainOptionalAndBounded() {
        store.startRun(km: 5, studyGoal: " \n ")
        XCTAssertNil(store.state.activeRun?.studyGoal)
        now += 1800
        store.tick()
        let record = store.state.runs.first!
        store.recordGoalOutcome(.done, for: record.id)
        XCTAssertNil(store.run(id: record.id)?.goalOutcome)
        store.startRun(km: 5, studyGoal: String(repeating: "a", count: 500))
        XCTAssertEqual(store.state.activeRun?.studyGoal?.count, StudyGoal.characterLimit)
    }

    func testGroupGoalIsPersonalAndNeverAddedToTheInvite() async throws {
        let invite = store.createInvite(km: 5, startsIn: 0)
        let originalURL = invite.url
        await store.startGroupRun(invite, studyGoal: "Review my notes")
        XCTAssertEqual(store.state.activeRun?.studyGoal, "Review my notes")
        XCTAssertEqual(store.state.activeRun?.group?.url, originalURL)
        XCTAssertFalse(originalURL.absoluteString.contains("Review"))
        now += 1800
        store.tick()
        XCTAssertEqual(store.state.runs.first?.studyGoal, "Review my notes")
    }

    func testExploreGoalAndDraftDoNotLeakIntoAnotherRunOrAccount() throws {
        store.studyGoalDraft = "A private draft"
        store.startExplore(route: [Cities.waterloo.coordinate, Cities.city(id: "toronto")!.coordinate],
                           km: 1, studyGoal: store.studyGoalDraft)
        XCTAssertEqual(store.state.activeRun?.studyGoal, "A private draft")
        XCTAssertEqual(store.studyGoalDraft, "")
        now += 360
        store.tick()
        store.startRun(km: 1)
        XCTAssertNil(store.state.activeRun?.studyGoal)
        store.studyGoalDraft = "Do not carry to another account"
        try store.useAccount(UUID())
        XCTAssertEqual(store.studyGoalDraft, "")
    }

    func testAnUnfinishedGoalIsOfferedAgainAndStaysPrivate() throws {
        func session(_ goal: String?, _ outcome: StudyGoalOutcome?) {
            store.startRun(km: 1, studyGoal: goal)
            now += 360
            store.tick()
            if let outcome { store.recordGoalOutcome(outcome, for: store.state.runs[0].id) }
        }
        XCTAssertNil(store.goalToContinue)
        session("Private essay", nil)
        XCTAssertNil(store.goalToContinue, "Only offered once the person says it isn't finished")
        store.recordGoalOutcome(.partly, for: store.state.runs[0].id)
        XCTAssertEqual(store.goalToContinue, "Private essay")
        session(nil, nil)
        XCTAssertEqual(store.goalToContinue, "Private essay", "A session without a goal doesn't lose it")

        store.startRun(km: 1)
        store.setActiveStudyGoal(store.goalToContinue, for: store.state.activeRun!.id)
        let run = try XCTUnwrap(store.state.activeRun)
        XCTAssertEqual(run.studyGoal, "Private essay")
        XCTAssertNil(store.goalPromptRunID)
        let live = RunActivityPresentation(run: run, destination: "Toronto", strict: false)
        let progress = store.progressSnapshot(userID: UUID(), at: now)
        for sent in [String(describing: live), String(describing: progress)] { XCTAssertFalse(sent.contains("essay")) }
        now += 360
        store.tick()
        store.recordGoalOutcome(.done, for: store.state.runs[0].id)
        XCTAssertNil(store.goalToContinue)
        session("Problem set", .notYet)
        XCTAssertEqual(store.goalToContinue, "Problem set")
    }

    func testGoalSheetRendersWithAnUnfinishedGoal() async throws {
        store.startRun(km: 1, studyGoal: "Finish chemistry questions 1–3 and check every answer against the notes")
        now += 360
        store.tick()
        store.recordGoalOutcome(.partly, for: store.state.runs[0].id)
        store.startRun(km: 1)
        let id = store.state.activeRun!.id
        for look in SnapshotLook.allCases {
            try await snapshot("goal-continue", look, wait: 1.5) {
                Color.gray.sheet(isPresented: .constant(true)) { StudyGoalPrompt(runID: id).environment(self.store).tint(Theme.accent).dynamicTypeSize(look.type) }
            }
        }
    }
}
