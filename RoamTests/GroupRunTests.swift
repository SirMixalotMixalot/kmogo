import XCTest
import SwiftUI
@testable import Roam

@MainActor
final class GroupRunTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let alice = UUID(uuidString: "30000000-0000-4000-8000-000000000001")!
    private let bob = UUID(uuidString: "30000000-0000-4000-8000-000000000002")!
    private let id = "40000000-0000-4000-8000-000000000001"
    private let token = "0123456789abcdef0123456789abcdef"

    private var invite: GroupInvite {
        GroupInvite(id: id, host: "Alice", start: start, km: 5, paceSecPerKm: 360, token: token)
    }

    private func fixture() -> CrewSnapshot {
        CrewSnapshot(session: CrewSession(id: id, hostID: alice, hostName: "Alice", startsAt: start, km: 5, pace: 360),
            members: [
                CrewMember(userID: alice, displayName: "Alice", status: .running, studySeconds: 600,
                           origin: "Waterloo", destination: "Toronto", updatedAt: start + 600),
                CrewMember(userID: bob, displayName: "Bob", status: .paused, studySeconds: 300,
                           origin: "Vancouver", destination: "Victoria", updatedAt: start + 600)
            ], serverNow: start + 600)
    }

    private func app(now: @escaping () -> Date) -> AppStore {
        let app = AppStore(fileURL: nil,
            routeProvider: { a, b in RouteResult(path: [a, b], km: 100, mode: .foot) },
            placeNamer: { _ in nil }, notificationsEnabled: false)
        app.clock = now
        app.completeOnboarding(name: "Alice", home: Cities.waterloo, pace: 360)
        app.state.currentLeg = Leg(from: Cities.waterloo, to: Cities.city(id: "toronto")!,
            path: [Cities.waterloo.coordinate, Cities.city(id: "toronto")!.coordinate],
            totalKm: 100, mode: .foot, startedAt: start)
        return app
    }

    func testPrivateInviteRoundTripsAndLegacyLinksRemainReadable() throws {
        XCTAssertEqual(try XCTUnwrap(GroupInvite(url: invite.url)), invite)
        let old = GroupInvite(host: "Old friend", start: start, km: 5, paceSecPerKm: 360)
        XCTAssertFalse(try XCTUnwrap(GroupInvite(url: old.url)).isSocial)
    }

    func testMalformedAndNonfiniteInvitesAreRejected() {
        for query in ["km=nan&pace=360", "km=inf&pace=360", "km=5&pace=0", "km=5&pace=999999",
                      "km=101&pace=360", "km=5&pace=360&key=short"] {
            XCTAssertNil(GroupInvite(url: URL(string: "roam://group?id=abc&start=1800000000&\(query)")!))
        }
        XCTAssertNil(GroupInvite(url: URL(string: "roam://group?id=abc&start=nan&km=5&pace=360")!))
        XCTAssertNil(GroupInvite(url: URL(string: "roam://group?id=abc&start=1e100&km=5&pace=360")!))
    }

    func testCrewDistanceAddsConfirmedContributionsWithoutMultiplyingIndividuals() {
        let snapshot = fixture()
        XCTAssertEqual(snapshot.combinedKm, 2.5, accuracy: 1e-9)
        XCTAssertEqual(snapshot.members[0].studySeconds, 600)
        XCTAssertEqual(snapshot.members[1].studySeconds, 300)
    }

    func testCrewTotalIgnoresAnimationAndClampsUnexpectedValues() {
        var snapshot = fixture()
        snapshot.members[0].studySeconds = -20
        snapshot.members[1].studySeconds = 99999
        XCTAssertEqual(snapshot.combinedKm, 5)
        snapshot = fixture()
        _ = snapshot.members[0].displaySeconds(at: start + 610, session: snapshot.session)
        XCTAssertEqual(snapshot.combinedKm, 2.5)
    }

    func testProgressAnimationStopsAfter15SecondsWithoutHeartbeat() {
        let snapshot = fixture()
        XCTAssertEqual(snapshot.members[0].displaySeconds(at: start + 610, session: snapshot.session), 610)
        XCTAssertEqual(snapshot.members[0].displaySeconds(at: start + 6000, session: snapshot.session), 615)
        XCTAssertFalse(snapshot.members[0].isStale(at: start + 635))
        XCTAssertTrue(snapshot.members[0].isStale(at: start + 636))
    }

    func testPausedBackgroundedAndTerminalMembersNeverAnimateForward() {
        var snapshot = fixture()
        for status in [CrewStatus.ready, .paused, .away, .finished, .left] {
            snapshot.members[0].status = status
            XCTAssertEqual(snapshot.members[0].displaySeconds(at: start + 610, session: snapshot.session), 600)
        }
    }

    func testProgressStopsAtSharedEndAndNoOneIsStudyingAfterDeadline() {
        var snapshot = fixture()
        snapshot.members[0].studySeconds = 1790
        snapshot.members[0].updatedAt = start + 1790
        XCTAssertEqual(snapshot.members[0].displaySeconds(at: start + 1810, session: snapshot.session), 1800)
        XCTAssertEqual(snapshot.studyingCount(at: start - 1), 0)
        XCTAssertEqual(snapshot.studyingCount(at: start + 610), 1)
        XCTAssertEqual(snapshot.studyingCount(at: start + 1830), 0)
    }

    func testCreateUsesCanonicalHostAndRequiresMatchingSession() async throws {
        var received: CrewCreate?
        var result = fixture()
        result.session.hostName = "Canonical Alice"
        let crew = GroupRunStore(create: { received = $0; return result })
        let created = await crew.create(invite: invite, userID: alice, origin: "Waterloo", destination: "Toronto")
        XCTAssertEqual(created?.host, "Canonical Alice")
        XCTAssertEqual(received?.p_token, token)
        XCTAssertTrue(crew.isJoined(invite))
    }

    func testChangedInviteCannotStartSocialRun() async {
        let crew = GroupRunStore(send: { _ in self.fixture() })
        var changed = invite
        changed.km = 10
        await crew.join(changed, userID: alice, origin: "Waterloo", destination: "Toronto")
        XCTAssertFalse(crew.isJoined(changed))
        XCTAssertNil(crew.snapshot)
        XCTAssertNotNil(crew.errorMessage)
    }

    func testSignedOutPollingDoesNotAccessBackend() async {
        var calls = 0
        let crew = GroupRunStore(send: { _ in calls += 1; return self.fixture() })
        let app = app(now: { self.start })
        app.lobbyInvite = invite
        await crew.poll(store: app)
        XCTAssertEqual(calls, 0)
    }

    func testPauseResumeAndPrivateGoalUseOnlyPersonalCreditInPayload() async throws {
        var now = start
        let app = app(now: { now })
        await app.startGroupRun(invite, studyGoal: "Private assignment title")
        var updates: [CrewUpdate] = []
        let crew = GroupRunStore(send: { updates.append($0); return self.fixture() })
        crew.useAccount(alice)
        now += 100
        app.pauseRun()
        await crew.poll(store: app)
        XCTAssertEqual(updates.last?.p_status, .paused)
        XCTAssertEqual(updates.last?.p_study_seconds, 100)
        now += 300
        await crew.poll(store: app)
        XCTAssertEqual(updates.last?.p_study_seconds, 100)
        app.resumeRun()
        now += 20
        await crew.poll(store: app)
        XCTAssertEqual(updates.last?.p_status, .running)
        XCTAssertEqual(updates.last?.p_study_seconds, 120)
        let json = String(decoding: try JSONEncoder().encode(try XCTUnwrap(updates.last)), as: UTF8.self)
        XCTAssertFalse(json.contains("Private assignment"))
        XCTAssertFalse(json.contains("latitude"))
        XCTAssertFalse(json.contains("longitude"))
        XCTAssertEqual(app.state.activeRun?.elapsed(at: now), 120)
    }

    func testFinishingUsesRecordedCreditInsteadOfDelayedCallbackTime() async throws {
        var now = start
        let app = app(now: { now })
        await app.startGroupRun(invite)
        let run = try XCTUnwrap(app.state.activeRun)
        now += 100
        app.finishRun(completed: false)
        now += 900
        var sent: CrewUpdate?
        let crew = GroupRunStore(send: { sent = $0; return self.fixture() })
        crew.useAccount(alice)
        await crew.finish(run: run, record: app.state.runs.first, store: app)
        XCTAssertEqual(sent?.p_study_seconds, 100)
        XCTAssertEqual(sent?.p_status, .left)
        XCTAssertEqual(app.state.runs.first?.duration, 100)
    }

    func testConnectionFailureKeepsPersonalTimerAndShowsRecoveryMessage() async throws {
        let app = app(now: { self.start })
        await app.startGroupRun(invite)
        let before = app.state.activeRun
        let crew = GroupRunStore(send: { _ in throw URLError(.notConnectedToInternet) })
        crew.useAccount(alice)
        await crew.poll(store: app)
        XCTAssertEqual(app.state.activeRun, before)
        XCTAssertNotNil(crew.errorMessage)
    }

    func testOfflineFinalContributionSurvivesRelaunchAndRetriesUntilAcknowledged() async throws {
        var now = start
        let app = app(now: { now })
        await app.startGroupRun(invite)
        now += 120
        app.finishRun(completed: false)
        let saved = try JSONEncoder().encode(app.state)
        app.state = try JSONDecoder().decode(GameState.self, from: saved)
        XCTAssertEqual(app.state.pendingCrewContributions?.first?.seconds, 120)
        var online = false
        var calls = 0
        let crew = GroupRunStore(send: { _ in
            calls += 1
            if !online { throw URLError(.notConnectedToInternet) }
            return self.fixture()
        })
        crew.useAccount(alice)
        await crew.poll(store: app)
        XCTAssertEqual(app.state.pendingCrewContributions?.count, 1)
        online = true
        await crew.poll(store: app)
        XCTAssertTrue(app.state.pendingCrewContributions?.isEmpty == true)
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(app.state.runs.first?.duration, 120)
    }

    func testAccountSwitchDiscardsAnInflightResponseAndOldCrew() async {
        var continuation: CheckedContinuation<CrewSnapshot, Never>?
        let crew = GroupRunStore(send: { _ in await withCheckedContinuation { continuation = $0 } })
        let task = Task { await crew.join(invite, userID: alice, origin: "A", destination: "B") }
        while continuation == nil { await Task.yield() }
        crew.useAccount(bob)
        continuation?.resume(returning: fixture())
        await task.value
        XCTAssertNil(crew.snapshot)
        XCTAssertEqual(crew.userID, bob)
        XCTAssertFalse(crew.isBusy)
    }

    func testOlderResponseCannotOverwriteNewerFinishedSnapshot() async throws {
        var continuations: [CheckedContinuation<CrewSnapshot, Never>] = []
        let crew = GroupRunStore(send: { _ in await withCheckedContinuation { continuations.append($0) } })
        crew.useAccount(alice)
        let app = app(now: { self.start + 600 })
        await app.startGroupRun(invite)
        let run = try XCTUnwrap(app.state.activeRun)
        let first = Task { await crew.publish(run: run, store: app) }
        while continuations.count < 1 { await Task.yield() }
        let last = Task { await crew.finish(run: run, record: nil, store: app) }
        while continuations.count < 2 { await Task.yield() }
        var final = fixture()
        final.members[0].status = .left
        continuations[1].resume(returning: final)
        await last.value
        continuations[0].resume(returning: fixture())
        await first.value
        XCTAssertEqual(crew.snapshot?.members[0].status, .left)
    }

    func testGroupRequiresPersonalRoadDestinationInsteadOfRandomExploreFallback() async {
        let app = app(now: { self.start })
        app.state.currentLeg = nil
        var requestedRoute = false
        app.routeProvider = { _, _ in requestedRoute = true; return .unavailable }
        app.lobbyInvite = invite
        await app.startGroupRun(invite)
        XCTAssertNil(app.state.activeRun)
        XCTAssertFalse(requestedRoute)
        XCTAssertNotNil(app.routeError)
    }

    func testGroupScreensRender() async throws {
        let store = AppStore(fileURL: nil, routeProvider: { a, b in RouteResult(path: [a, b], km: 100, mode: .foot) },
                             placeNamer: { _ in nil }, notificationsEnabled: false)
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        await store.setDestination(Cities.city(id: "toronto")!)
        let invite = GroupInvite(id: UUID().uuidString, host: "@alice", start: Date() + 90, km: 5, paceSecPerKm: 360,
                                 token: String(repeating: "a", count: 32))
        func dress(_ view: some View) -> some View {
            view.tint(Theme.accent).environment(store).environment(AccountStore()).environment(GroupRunStore())
        }
        for look in SnapshotLook.allCases {
            try await self.snapshot("group-create", look) { dress(GroupRunCreateView(defaultKm: 5) { _ in }) }
            try await self.snapshot("group-lobby", look) { dress(LobbyView(invite: invite)) }
        }
        // A timer-only invite has nothing to join, so its screen is the one after joining.
        try await self.snapshot("group-lobby-joined") {
            dress(LobbyView(invite: GroupInvite(host: "@alice", start: Date() + 90, km: 5, paceSecPerKm: 360)))
        }
        await store.startGroupRun(GroupInvite(id: invite.id, host: "@alice", start: Date() - 300, km: 5, paceSecPerKm: 360, token: invite.token))
        let run = try XCTUnwrap(store.state.activeRun)
        try await self.snapshot("group-run", wait: 1.5) { dress(ActiveRunView(run: run)) }
    }

    func testCrewScreenProofAtStartingLineAndDuringRun() throws {
        var snapshot = fixture()
        let more = ["Rita", "Mikayla"]
        for (index, name) in more.enumerated() {
            snapshot.members.append(CrewMember(userID: UUID(), displayName: name,
                status: .running, studySeconds: Double(200 + index * 100), origin: "Montréal",
                destination: "Québec City", updatedAt: start + 600))
        }
        for (name, now) in [("crew-starting-line", start - 30), ("crew-live-progress", start + 600)] {
            var scene = snapshot
            if now < start {
                for index in scene.members.indices {
                    scene.members[index].status = .ready
                    scene.members[index].studySeconds = 0
                    scene.members[index].updatedAt = now
                }
            }
            let view = CrewBoard(snapshot: scene, userID: alice, now: now)
                .padding().frame(width: 390).background(Color.white).environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.uiImage)
            XCTAssertGreaterThan(image.size.height, 200)
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
