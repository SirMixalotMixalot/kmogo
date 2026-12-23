import XCTest
import SwiftUI
@testable import Roam

@MainActor
final class StudyFlowPolishTests: XCTestCase {
    func testReduceMotionAndExplicitOptOutBothStopAvatarAnimation() {
        XCTAssertFalse(MotionPreferences.animatesAvatar(enabled: true, reduceMotion: true, paused: false))
        XCTAssertFalse(MotionPreferences.animatesAvatar(enabled: false, reduceMotion: false, paused: false))
        XCTAssertFalse(MotionPreferences.animatesAvatar(enabled: true, reduceMotion: false, paused: true))
        XCTAssertTrue(MotionPreferences.animatesAvatar(enabled: true, reduceMotion: false, paused: false))
    }

    func testPostStartGoalDoesNotRestartTimerAndCannotChangeAnotherSession() async throws {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let store = AppStore(fileURL: nil, routeProvider: { a, b in
            RouteResult(path: [a, b], km: 100, mode: .foot)
        }, notificationsEnabled: false)
        store.clock = { now }
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        await store.setDestination(Cities.city(id: "toronto")!)
        store.startRun(km: 5)
        let run = try XCTUnwrap(store.state.activeRun)
        XCTAssertEqual(store.goalPromptRunID, run.id)
        now += 120
        store.setActiveStudyGoal(" Read chapter 4 ", for: run.id)
        XCTAssertEqual(store.state.activeRun?.studyGoal, "Read chapter 4")
        XCTAssertEqual(store.state.activeRun?.elapsed(at: now), 120)
        XCTAssertEqual(store.state.activeRun?.realEndDate, run.realEndDate)
        XCTAssertNil(store.goalPromptRunID)
        store.finishRun(completed: false)
        store.startRun(km: 5)
        store.setActiveStudyGoal("Wrong session", for: run.id)
        XCTAssertNil(store.state.activeRun?.studyGoal)
    }

    func testGoalPromptAndStaticAvatarRenderingProof() throws {
        let content = VStack(alignment: .leading, spacing: 24) {
            StudyGoalPromptContent(goal: .constant("Finish practice questions 1–3"), onFinish: { _ in })
            HStack { RunnerSprite(paused: true); Text("Avatar motion off · progress stays visible") }
                .padding(.top)
        }.padding(24).frame(width: 390).background(Color.white).tint(Theme.orange).environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage)
        let attachment = XCTAttachment(image: image)
        attachment.name = "study-goal-and-static-avatar"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
