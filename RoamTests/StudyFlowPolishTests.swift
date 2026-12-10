import XCTest
import SwiftUI
import UIKit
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

    func testGoalPromptAndStaticAvatarRenderingProof() async throws {
        let content = VStack(alignment: .leading, spacing: 24) {
            StudyGoalPromptContent(goal: .constant("Finish practice questions 1–3"), onFinish: { _ in })
            HStack { RunnerSprite(paused: true); Text("Avatar motion off · progress stays visible") }
                .padding(.top)
        }.padding(24).frame(width: 390).background(Color.white).tint(Theme.orange).environment(\.colorScheme, .light)
        // ImageRenderer cannot draw UIKit-backed TextFields. Host the actual
        // view hierarchy so the proof includes the native input control.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let oldKeyWindow = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        let controller = UIHostingController(rootView: content)
        window.rootViewController = controller
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 740)
        window.makeKeyAndVisible()
        defer { window.isHidden = true; oldKeyWindow?.makeKeyAndVisible() }
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        let image = UIGraphicsImageRenderer(size: controller.view.bounds.size).image { _ in
            controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "study-goal-and-static-avatar"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
