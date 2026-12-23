import XCTest
@testable import Roam

/// Each test reproduces a problem found while reviewing PRs 17–19.
@MainActor
final class StackReviewTests: XCTestCase {
    private let alice = UUID()
    private let bob = UUID()

    private func makeStore(clock: @escaping () -> Date) async throws -> AppStore {
        let store = AppStore(fileURL: nil, routeProvider: { a, b in
            RouteResult(path: [a, b], km: 100, mode: .foot)
        }, placeNamer: { _ in nil }, notificationsEnabled: false)
        try store.useAccount(alice)
        store.clock = clock
        store.completeOnboarding(name: "Private name", home: Cities.waterloo, pace: 360)
        store.publicUsername = "alice"
        await store.setDestination(Cities.city(id: "toronto")!)
        return store
    }

    private func snapshot(_ invite: GroupInvite, status: CrewStatus, serverNow: Date) -> CrewSnapshot {
        CrewSnapshot(session: CrewSession(id: invite.id, hostID: alice, hostName: "@alice",
            startsAt: invite.start, km: invite.km, pace: invite.paceSecPerKm), members: [
                CrewMember(userID: alice, displayName: "@alice", status: status, studySeconds: 1795,
                           origin: "Waterloo", destination: "Toronto", updatedAt: serverNow),
                CrewMember(userID: bob, displayName: "@bob", status: .running, studySeconds: 1700,
                           origin: "Vancouver", destination: "Whistler", updatedAt: serverNow)
            ], serverNow: serverNow)
    }

    private func invite(endingAt end: Date) -> GroupInvite {
        GroupInvite(id: UUID().uuidString.lowercased(), host: "@alice", start: end - 1800, km: 5,
                    paceSecPerKm: 360, token: String(repeating: "a", count: 32))
    }

    func testFastPhoneClockDoesNotTurnAFinisherIntoAnEarlyLeaver() async throws {
        let invite = invite(endingAt: Date())
        var phoneNow = invite.start
        var serverNow = invite.end - 5
        var sent: [CrewStatus] = []
        let store = try await makeStore { phoneNow }
        // Same rule as roam_group_sync: finishing before the server's end time counts as leaving.
        let crew = GroupRunStore(send: { update in
            sent.append(update.p_status)
            let status: CrewStatus = update.p_status == .finished && serverNow < invite.end ? .left : update.p_status
            return self.snapshot(invite, status: status, serverNow: serverNow)
        })
        await crew.join(invite, userID: alice, origin: "Waterloo", destination: "Toronto")
        await store.startGroupRun(invite)
        phoneNow = invite.end + 0.5
        store.tick()
        XCTAssertEqual(store.state.runs.first?.completed, true)

        await crew.poll(store: store)
        XCTAssertFalse(sent.contains(.finished), "Reported the finish before the server's timer ended")
        XCTAssertEqual(store.state.pendingCrewContributions?.count, 1)

        phoneNow = invite.end + 30
        serverNow = invite.end + 25
        await crew.poll(store: store)
        XCTAssertEqual(sent.last, .finished)
        XCTAssertEqual(store.state.pendingCrewContributions?.count, 0)
        XCTAssertEqual(store.state.runs.first?.crewAttendance?.people.first { $0.id == alice }?.status, .finished)
    }

    func testSavedFinishIsNeverDowngradedToLeft() {
        let invite = invite(endingAt: Date())
        let finished = CrewAttendance(snapshot(invite, status: .finished, serverNow: invite.end))
        let wrong = CrewAttendance(snapshot(invite, status: .left, serverNow: invite.end + 5))
        XCTAssertEqual(finished.merging(wrong).people.first { $0.id == alice }?.status, .finished)
        XCTAssertEqual(wrong.merging(CrewAttendance(snapshot(invite, status: .finished, serverNow: invite.end + 9)))
            .people.first { $0.id == alice }?.status, .finished)
    }

    func testRosterStillLoadsWhenPhoneClockIsAheadAndNoHeartbeatSucceeded() async throws {
        let invite = invite(endingAt: Date())
        var phoneNow = invite.start
        let store = try await makeStore { phoneNow }
        await store.startGroupRun(invite)
        phoneNow = invite.end + 60
        store.tick()
        let record = try XCTUnwrap(store.state.runs.first)
        store.saveCrewAttendance(CrewAttendance(snapshot(invite, status: .finished, serverNow: invite.end - 20)), for: record.id)
        XCTAssertEqual(store.state.runs.first?.crewAttendance?.people.count, 2)
    }

    func testOldAndLegacyCrewSessionsDoNotShowARefreshError() async throws {
        let invite = invite(endingAt: Date())
        var phoneNow = invite.start
        var calls = 0
        let store = try await makeStore { phoneNow }
        let crew = GroupRunStore(history: { _ in calls += 1; throw URLError(.notConnectedToInternet) })
        crew.useAccount(alice)
        await store.startGroupRun(invite)
        phoneNow = invite.end
        store.tick()
        var record = try XCTUnwrap(store.state.runs.first)
        await crew.refreshHistory(for: record, store: store)
        XCTAssertNotNil(crew.historyError)

        record.groupID = "abc123"
        await crew.refreshHistory(for: record, store: store)
        XCTAssertNil(crew.historyError, "An earlier session's error leaked onto a legacy session")

        record.groupID = invite.id
        phoneNow = invite.end + 8 * 86_400
        await crew.refreshHistory(for: record, store: store)
        XCTAssertNil(crew.historyError)
        XCTAssertEqual(calls, 1, "The server deletes crews after seven days, so there is nothing to ask for")
    }

    func testGroupRunNearACityNeverDefaultsToZeroMinutes() {
        XCTAssertEqual(GroupRunCreateView.customMinutes(km: 0.2, pace: 360), 10)
        XCTAssertEqual(GroupRunCreateView.customMinutes(km: 5.5, pace: 360), 30)
        XCTAssertEqual(GroupRunCreateView.customMinutes(km: 500, pace: 360), 600)
    }

    func testReturnKeySubmitsTheGoalAndKeepsItsText() {
        XCTAssertEqual(StudyGoal.submitted("Read chapter 4\n"), "Read chapter 4")
        XCTAssertNil(StudyGoal.submitted("Read chapter 4"))
        XCTAssertNil(StudyGoal.submitted("Pasted\ntwo lines"))
    }

    func testStoppingAFewMetresShortStillArrives() async throws {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let store = AppStore(fileURL: nil, routeProvider: { a, b in
            RouteResult(path: [a, b], km: 5, mode: .foot)
        }, placeNamer: { _ in nil }, notificationsEnabled: false)
        store.clock = { now }
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        await store.setDestination(Cities.city(id: "toronto")!)
        store.startRun(km: 5)
        now += 1790 // 10 seconds, about 28 metres, short
        store.finishRun(completed: false)
        XCTAssertNil(store.state.currentLeg)
        XCTAssertEqual(store.state.currentCity?.id, "toronto")
        XCTAssertEqual(try XCTUnwrap(store.state.runs.first).distanceKm, 1790.0 / 360, accuracy: 1e-8)
    }

    func testUpdatingWhileOfflineDoesNotLockAnExistingRunnerOut() {
        func gate(loaded: Bool, name: String? = nil, cached: String? = nil, journey: Bool, run: Bool = false) -> IdentityGate {
            .resolve(hasSession: true, profileLoaded: loaded, username: name, cachedUsername: cached,
                     hasJourney: journey, hasOpenRun: run)
        }
        XCTAssertEqual(gate(loaded: false, journey: true), .open)
        XCTAssertEqual(gate(loaded: true, journey: true, run: true), .open)
        XCTAssertEqual(gate(loaded: true, journey: true), .username)
        XCTAssertEqual(gate(loaded: false, journey: false), .account)
        XCTAssertEqual(gate(loaded: true, name: "alice", journey: false), .open)
    }
}

/// Problems found in a second review, of the fixes themselves.
@MainActor
final class StackReviewFollowUpTests: XCTestCase {
    private let alice = UUID()

    private func makeStore(clock: @escaping () -> Date) async throws -> AppStore {
        let store = AppStore(fileURL: nil, routeProvider: { a, b in
            RouteResult(path: [a, b], km: 100, mode: .foot)
        }, placeNamer: { _ in nil }, notificationsEnabled: false)
        try store.useAccount(alice)
        store.clock = clock
        store.completeOnboarding(name: "Private name", home: Cities.waterloo, pace: 360)
        await store.setDestination(Cities.city(id: "toronto")!)
        return store
    }

    private func invite(endingAt end: Date) -> GroupInvite {
        GroupInvite(id: UUID().uuidString.lowercased(), host: "@alice", start: end - 1800, km: 5,
                    paceSecPerKm: 360, token: String(repeating: "a", count: 32))
    }

    private func snapshot(_ invite: GroupInvite, status: CrewStatus, serverNow: Date) -> CrewSnapshot {
        CrewSnapshot(session: CrewSession(id: invite.id, hostID: alice, hostName: "@alice",
            startsAt: invite.start, km: invite.km, pace: invite.paceSecPerKm), members: [
                CrewMember(userID: alice, displayName: "@alice", status: status, studySeconds: 1795,
                           origin: "Waterloo", destination: "Toronto", updatedAt: serverNow)
            ], serverNow: serverNow)
    }

    func testReturnKeepsEveryLineOfAPastedGoal() {
        XCTAssertEqual(StudyGoal.submitted("Q1\nQ2\n"), "Q1\nQ2")
        XCTAssertEqual(StudyGoal.submitted("Q1\n\n"), "Q1")
    }

    func testAHeldFinishIsSentAsSoonAsTheServerTimerEnds() async throws {
        let invite = invite(endingAt: Date())
        var finished = false
        var sent: [CrewStatus] = []
        let store = try await makeStore { finished ? Date() : invite.end - 1700 }
        let crew = GroupRunStore(send: { update in
            sent.append(update.p_status)
            return self.snapshot(invite, status: update.p_status, serverNow: Date() - 1)
        })
        await crew.join(invite, userID: alice, origin: "Waterloo", destination: "Toronto")
        await store.startGroupRun(invite)
        let run = try XCTUnwrap(store.state.activeRun)
        // Invites start on a whole second, so the end can be up to half a second away.
        try await Task.sleep(for: .seconds(max(0, invite.end.timeIntervalSinceNow) + 0.05))
        finished = true
        store.tick()
        XCTAssertEqual(store.state.pendingCrewContributions?.count, 1)
        XCTAssertFalse(sent.contains(.finished))
        await crew.finish(run: run, record: store.state.runs.first, store: store)
        XCTAssertEqual(sent.last, .finished, "The finish waited for the next poll")
        XCTAssertEqual(store.state.pendingCrewContributions?.count, 0)
    }

    func testAFastClockAfterARelaunchAsksTheServerForTheTimeFirst() async throws {
        let invite = invite(endingAt: Date() - 1)
        var phoneNow = invite.start
        let store = try await makeStore { phoneNow }
        await store.startGroupRun(invite)
        phoneNow = invite.end + 0.5
        store.tick()
        XCTAssertEqual(store.state.pendingCrewContributions?.count, 1)

        var sent: [CrewStatus] = []
        let relaunched = GroupRunStore(send: { update in
            sent.append(update.p_status)
            return self.snapshot(invite, status: update.p_status, serverNow: Date() - 30) // the phone is 30 seconds fast
        })
        relaunched.useAccount(alice)
        phoneNow = Date()
        await relaunched.poll(store: store)
        XCTAssertFalse(sent.contains(.finished), "Trusted a phone clock the server hadn't confirmed")
        XCTAssertEqual(store.state.pendingCrewContributions?.count, 1)
    }

    func testARecapWithoutAnyServerRosterKeepsRefreshing() async throws {
        let invite = invite(endingAt: Date())
        var phoneNow = invite.start
        let store = try await makeStore { phoneNow }
        await store.startGroupRun(invite)
        phoneNow = invite.end
        store.tick()
        XCTAssertEqual(store.state.runs.first?.crewAttendance?.hasUnresolvedResults, true)
    }

    func testARetryDoesNotHideTheErrorUntilItSucceeds() async throws {
        let invite = invite(endingAt: Date())
        var phoneNow = invite.start
        let store = try await makeStore { phoneNow }
        await store.startGroupRun(invite)
        phoneNow = invite.end
        store.tick()
        let record = try XCTUnwrap(store.state.runs.first)
        var errorDuringRetry: String?
        var crew: GroupRunStore!
        crew = GroupRunStore(history: { _ in
            errorDuringRetry = crew.historyError
            throw URLError(.notConnectedToInternet)
        })
        crew.useAccount(alice)
        await crew.refreshHistory(for: record, store: store)
        XCTAssertNil(errorDuringRetry)
        await crew.refreshHistory(for: record, store: store)
        XCTAssertNotNil(errorDuringRetry)
    }
}
