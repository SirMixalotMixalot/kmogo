import Supabase
import SwiftUI
import XCTest
@testable import Roam

@MainActor
final class WeeklyStudyTimeTests: XCTestCase {
    private let monday = ISO8601DateFormatter().date(from: "2026-12-21T00:00:00Z")!
    private var store: AppStore!

    override func setUp() async throws { store = AppStore(fileURL: nil, notificationsEnabled: false) }
    override func tearDown() async throws { store = nil }

    /// Hours after Monday 00:00 UTC.
    private func seconds(_ runs: [ClosedRange<Double>], now: Double = 100) -> Int {
        store.clock = { [monday] in monday + now * 3600 }
        store.state.runs = runs.map { .sample(start: monday + $0.lowerBound * 3600, end: monday + $0.upperBound * 3600) }
        return store.studySeconds(from: monday, to: monday + 7 * 86_400)
    }

    func testAddsRunsInsideTheWeekOnly() {
        XCTAssertEqual(seconds([]), 0)
        XCTAssertEqual(seconds([10...11, 1...1.5, -5 ... -4, 168...170], now: 200), 5400)
    }

    func testRunCrossingEitherBoundaryIsSplitThere() {
        XCTAssertEqual(seconds([-1...0.5]), 1800)
        XCTAssertEqual(seconds([167...169], now: 200), 3600)
        XCTAssertEqual(seconds([-2...0]), 0)
    }

    func testOverlappingAndFutureTimeNeverExceedsTheClock() {
        XCTAssertEqual(seconds([1...3, 2...4, 2...2.5]), 3 * 3600)
        XCTAssertEqual(seconds([1...9], now: 2), 3600)
        store.state.runs = [.sample(start: monday + 7200, end: monday + 3600)]
        XCTAssertEqual(store.studySeconds(from: monday, to: monday + 7 * 86_400), 0)
    }

    func testBreaksAndAnEarlyFinishAreNotCounted() {
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        var now = monday + 3600
        store.clock = { now }
        store.startExplore(route: [Coordinate(lat: 0, lon: 0), Coordinate(lat: 0, lon: 0.05)], km: 5)
        now += 600
        store.pauseRun()
        XCTAssertEqual(store.studySeconds(from: monday, to: monday + 7 * 86_400), 0, "Only saved runs count")
        now += 1200
        store.resumeRun()
        now += 300
        store.finishRun()
        XCTAssertEqual(store.studySeconds(from: monday, to: monday + 7 * 86_400), 900)
        XCTAssertNil(store.state.runs.first?.cheated)
    }

    private func startCheatRun(warp: Double) -> Date {
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        store.cheatsAllowed = true
        store.state.cheats = Cheats(unlocked: true, warp: warp)
        store.clock = { [monday] in monday + 3600 }
        store.startExplore(route: [Coordinate(lat: 0, lon: 0), Coordinate(lat: 0, lon: 0.05)], km: 5)
        return monday + 3600
    }

    func testCheatRunsNeverCount() async {
        // Warped, even when it ends on its own after cheats are switched off.
        let start = startCheatRun(warp: 60)
        store.state.cheats = Cheats()
        store.clock = { start + 5 * 3600 }
        store.tick()
        XCTAssertEqual(store.state.runs.map(\.cheated), [true])

        // Finished instantly.
        store.state.runs = []
        _ = startCheatRun(warp: 1)
        store.cheatFinishRun()
        XCTAssertEqual(store.state.runs.map(\.cheated), [true])

        store.state.runs = []
        store.routeProvider = { RouteResult(path: [$0, $1], km: Geo.distanceKm($0, $1), mode: .road) }
        store.clock = { [monday] in monday + 6 * 86_400 }
        await store.addSampleRuns()
        XCTAssertEqual(store.state.runs.map(\.cheated), [true, true, true, true])

        store.state.runs.append(.sample(start: monday + 60, end: monday + 120))
        XCTAssertEqual(store.studySeconds(from: monday, to: monday + 7 * 86_400), 60, "Only the real run counts")
    }

    func testRunsSavedBeforeTheCheatMarkStillOpen() throws {
        let run = RunRecord.sample(start: monday, end: monday + 60)
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(run)) as? [String: Any])
        saved["cheated"] = nil
        let old = try JSONDecoder().decode(RunRecord.self, from: JSONSerialization.data(withJSONObject: saved))
        XCTAssertEqual(old, run)
        var cheat = run
        cheat.cheated = true
        XCTAssertEqual(try JSONDecoder().decode(RunRecord.self, from: JSONEncoder().encode(cheat)).cheated, true)
    }

    func testResetExplainsTimeAlreadyOnTheBoard() {
        XCTAssertFalse(SettingsView.resetMessage(onWeeklyBoard: false).contains("weekly board"))
        XCTAssertTrue(SettingsView.resetMessage(onWeeklyBoard: true).contains("stays until it resets on Monday, unless you leave"))
    }
}

@MainActor
final class WeeklyBoardTests: XCTestCase {
    private static let me = "00000000-0000-4000-8000-000000000123"
    private static let board = "/rest/v1/rpc/roam_weekly_board"
    private static let choice = "/rest/v1/rpc/roam_set_weekly_board"
    private static let report = "/rest/v1/rpc/roam_report_weekly_study"
    private let monday = ISO8601DateFormatter().date(from: "2026-12-21T00:00:00Z")!
    private var account: AccountStore!
    private var store: AppStore!
    private var transport: URLSession!
    private var server: RecoveryHTTPStub.State { RecoveryHTTPStub.state }

    override func setUp() async throws {
        server.reset()
        Diagnostics.shared.clear()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecoveryHTTPStub.self]
        transport = URLSession(configuration: configuration)
        account = AccountStore(client: SupabaseClient(
            supabaseURL: URL(string: "https://roam-board.test")!, supabaseKey: "test-publishable-key",
            options: SupabaseClientOptions(
                auth: .init(storage: RecoveryMemoryStorage(), autoRefreshToken: false, emitLocalSessionAsInitialSession: true),
                global: .init(session: transport))))
        store = AppStore(fileURL: nil, notificationsEnabled: false)
        store.clock = { [monday] in monday + 3 * 86_400 }
        store.state.runs = [.sample(start: monday + 3600, end: monday + 7200)]
    }

    override func tearDown() async throws {
        account = nil
        store = nil
        transport.invalidateAndCancel()
        transport = nil
    }

    func testNothingIsReportedUntilJoining() async throws {
        try await signIn(board: json(joined: false))
        XCTAssertEqual(account.weeklyBoard?.joined, false)
        XCTAssertEqual(account.weeklyBoard?.weekStartsAt, monday)
        XCTAssertEqual(calls(Self.report).count, 0)

        server.respond(to: "POST \(Self.choice)", status: 200, json: json(entries: [entry(nil, 0)]))
        server.respond(to: "POST \(Self.report)", status: 200, json: json(entries: [entry(1, 60)]))
        let joined = await account.setWeeklyBoard(joined: true, store: store)
        XCTAssertTrue(joined)
        XCTAssertEqual(try body(of: XCTUnwrap(calls(Self.choice).last))["p_joined"] as? Bool, true)
        let sent = try body(of: XCTUnwrap(calls(Self.report).last))
        XCTAssertEqual(sent["p_seconds"] as? Int, 3600)
        XCTAssertEqual(sent["p_week"] as? String, "2026-12-21")
        for request in try [body(of: XCTUnwrap(calls(Self.choice).last)), sent] {
            XCTAssertEqual((request["p_user_id"] as? String)?.lowercased(), Self.me)
        }
        XCTAssertEqual(account.weeklyBoard?.entries.first?.rank, 1)

        // Only new study time is reported again.
        await account.refresh(store: store)
        XCTAssertEqual(calls(Self.report).count, 1)
        store.state.runs.append(.sample(start: monday + 9000, end: monday + 9600))
        await account.refresh(store: store)
        XCTAssertEqual(try body(of: XCTUnwrap(calls(Self.report).last))["p_seconds"] as? Int, 4200)
    }

    func testLeavingStopsReporting() async throws {
        server.respond(to: "POST \(Self.report)", status: 200, json: json(entries: [entry(1, 60)]))
        try await signIn(board: json(entries: [entry(nil, 0)]))
        XCTAssertEqual(calls(Self.report).count, 1)
        server.respond(to: "POST \(Self.choice)", status: 200, json: json(joined: false))
        await account.setWeeklyBoard(joined: false, store: store)
        XCTAssertEqual(try body(of: XCTUnwrap(calls(Self.choice).last))["p_joined"] as? Bool, false)
        store.state.runs.append(.sample(start: monday + 9000, end: monday + 9600))
        await account.refresh(store: store)
        XCTAssertEqual(account.weeklyBoard?.joined, false)
        XCTAssertEqual(calls(Self.report).count, 1)
    }

    func testMissingMigrationLeavesFriendsWorkingAndIsNotRetried() async throws {
        server.respond(to: "POST \(Self.board)", status: 404, json: ["code": "PGRST202", "message": "Not found"])
        try await signIn(board: nil)
        XCTAssertEqual(account.weeklyBoardProblem, .unavailable)
        XCTAssertNil(account.weeklyBoard)
        XCTAssertNil(account.errorMessage)
        XCTAssertEqual(account.friends.count, 2)
        XCTAssertEqual(Diagnostics.shared.entries.map(\.operation), [.weeklyBoard])
        await account.refresh(store: store)
        XCTAssertEqual(calls(Self.board).count, 1)

        // Opening Friends again checks once more, so an update needs no relaunch.
        server.respond(to: "POST \(Self.board)", status: 200, json: json(joined: false))
        await account.refreshWeeklyBoard(store: store, reload: true)
        XCTAssertNil(account.weeklyBoardProblem)
    }

    func testFailedLoadLeavesFriendsWorkingAndRecovers() async throws {
        try await signIn(board: nil)
        XCTAssertEqual(account.weeklyBoardProblem, .failed)
        XCTAssertEqual(account.friends.count, 2)
        XCTAssertNil(account.errorMessage)
        try await show("12-failed", WeeklyBoardView())
        server.respond(to: "POST \(Self.board)", status: 200, json: json(joined: false))
        await account.refresh(store: store)
        XCTAssertEqual(account.weeklyBoard?.joined, false)
        XCTAssertNil(account.weeklyBoardProblem)
    }

    func testRefusedReportKeepsTheBoardAndIsNotRepeated() async throws {
        server.respond(to: "POST \(Self.report)", status: 400, json: ["code": "22023", "message": "Impossible study time"])
        try await signIn(board: json(entries: [entry(nil, 0)]))
        XCTAssertEqual(account.weeklyBoardProblem, .failed)
        XCTAssertEqual(account.weeklyBoard?.entries.count, 1)
        XCTAssertNil(account.errorMessage)
        await account.refresh(store: store)
        XCTAssertEqual(calls(Self.report).count, 1)
        XCTAssertNil(account.weeklyBoardProblem)
    }

    func testFailedReportIsSentAgain() async throws {
        server.respond(to: "POST \(Self.report)", status: 503, json: ["message": "Unavailable"])
        try await signIn(board: json(entries: [entry(nil, 0)]))
        server.respond(to: "POST \(Self.report)", status: 200, json: json(entries: [entry(1, 60)]))
        await account.refresh(store: store)
        XCTAssertEqual(account.weeklyBoard?.entries.first?.studyMinutes, 60)
        XCTAssertNil(account.weeklyBoardProblem)
    }

    func testNewWeekIsFetchedAndSignOutClearsTheBoard() async throws {
        server.respond(to: "POST \(Self.report)", status: 200, json: json(entries: [entry(1, 60)]))
        try await signIn(board: json(entries: [entry(nil, 0)]))
        store.clock = { [monday] in monday + 7 * 86_400 }
        server.respond(to: "POST \(Self.board)", status: 200, json: json(week: "2026-12-28", reset: "2027-01-04", entries: [entry(nil, 0)]))
        await account.refresh(store: store)
        XCTAssertEqual(account.weeklyBoard?.weekStartsAt, monday + 7 * 86_400)
        XCTAssertEqual(calls(Self.report).count, 1, "Last week's time isn't reported for the new week")

        server.respond(to: "POST /auth/v1/logout", status: 204, json: [:])
        await account.signOut(store: store)
        XCTAssertNil(account.weeklyBoard)
    }

    func testTimeLostOnTheServerIsSentAgainWithoutLooping() async throws {
        server.respond(to: "POST \(Self.report)", status: 200, json: json(entries: [entry(1, 60)]))
        try await signIn(board: json(entries: [entry(nil, 0)]))
        XCTAssertEqual(calls(Self.report).count, 1)

        // Left and rejoined on another phone: the server is back to zero.
        await account.refreshWeeklyBoard(store: store, reload: true)
        XCTAssertEqual(calls(Self.report).count, 2)
        XCTAssertEqual(account.weeklyBoard?.entries.first?.studyMinutes, 60)

        // The same, but the other phone's leave was loaded in between.
        server.respond(to: "POST \(Self.board)", status: 200, json: json(joined: false))
        await account.refreshWeeklyBoard(store: store, reload: true)
        server.respond(to: "POST \(Self.board)", status: 200, json: json(entries: [entry(nil, 0)]))
        await account.refreshWeeklyBoard(store: store, reload: true)
        XCTAssertEqual(calls(Self.report).count, 3)
    }

    func testHigherOrTrimmedServerTimeIsNotReportedAgain() async throws {
        for minutes in [90, 30] {
            server.reset()
            server.respond(to: "POST \(Self.report)", status: 200, json: json(entries: [entry(1, minutes)]))
            try await signIn(board: json(entries: [entry(nil, 0)]))
            server.respond(to: "POST \(Self.board)", status: 200, json: json(entries: [entry(1, minutes)]))
            for _ in 0..<3 { await account.refreshWeeklyBoard(store: store, reload: true) }
            XCTAssertEqual(calls(Self.report).count, 1, "Server shows \(minutes) minutes")
            server.respond(to: "POST /auth/v1/logout", status: 204, json: [:])
            await account.signOut(store: store)
            store.state.runs = [.sample(start: monday + 3600, end: monday + 7200)]
        }
    }

    func testChangingFriendsReloadsTheBoard() async throws {
        try await signIn(board: json(joined: false))
        XCTAssertEqual(calls(Self.board).count, 1)
        server.respond(to: "POST /rest/v1/rpc/roam_remove_friend", status: 200, json: true)
        server.respond(to: "POST /rest/v1/rpc/roam_accept_friend", status: 200, json: true)
        await account.removeFriendship(UUID(), store: store)
        XCTAssertEqual(calls(Self.board).count, 2)
        await account.acceptFriendship(UUID(), store: store)
        XCTAssertEqual(calls(Self.board).count, 3)
        await account.refresh(store: store)
        XCTAssertEqual(calls(Self.board).count, 3)
    }

    func testReloadDuringAnotherRefreshRunsOnceAfterwards() async throws {
        try await signIn(board: json(joined: false))
        // The first caller goes away, as a closing screen does. The others still get a fresh board.
        server.delay = 0.3
        let first = Task { await account.refreshWeeklyBoard(store: store, reload: true) }
        while calls(Self.board).count < 2 { try await Task.sleep(for: .milliseconds(5)) }
        first.cancel()
        server.respond(to: "POST \(Self.board)", status: 200, json: json(entries: [entry(1, 60)]))
        server.respond(to: "POST \(Self.report)", status: 200, json: json(entries: [entry(1, 60)]))
        async let second: Void = account.refreshWeeklyBoard(store: store, reload: true)
        async let third: Void = account.refreshWeeklyBoard(store: store, reload: true)
        _ = await (second, third)
        XCTAssertEqual(calls(Self.board).count, 3)
        XCTAssertEqual(account.weeklyBoard?.joined, true)
        XCTAssertNil(account.weeklyBoardProblem)
    }

    /// Attaches a picture of each state for review.
    func testStatesRender() async throws {
        try await signIn(board: json(joined: false), sharing: false)
        try await show("1-invitation", WeeklyBoardView())
        try await show("2-friends-row-off", FriendsView())

        store.state.runs = []
        server.respond(to: "POST \(Self.board)", status: 200, json: json(entries: [entry(nil, 0)]))
        await account.refreshWeeklyBoard(store: store, reload: true)
        try await show("3-no-friends-joined", WeeklyBoardView())

        let idle = [entry(nil, 0), entry(nil, 0, "sam_reads"), entry(nil, 0, "lee")]
        server.respond(to: "GET /rest/v1/roam_profiles", status: 200, json: [profile(sharing: true)])
        server.respond(to: "POST \(Self.board)", status: 200, json: json(entries: idle))
        await account.refresh(store: store)
        await account.refreshWeeklyBoard(store: store, reload: true)
        try await show("4-nobody-studied", WeeklyBoardView())

        let ranked = [entry(1, 913, "sam_reads"), entry(2, 253), entry(2, 253, "a_twenty_letter_name"),
                      entry(4, 25, "lee"), entry(nil, 0, "robin")]
        server.respond(to: "POST \(Self.board)", status: 200, json: json(entries: ranked))
        await account.refreshWeeklyBoard(store: store, reload: true)
        XCTAssertEqual(account.weeklyBoard?.entries.map(\.rank), [1, 2, 2, 4, nil])
        try await show("5-ranking", WeeklyBoardView())
        try await show("6-ranking-dark", WeeklyBoardView().environment(\.colorScheme, .dark), dark: true)
        try await show("7-ranking-large-text", WeeklyBoardView().environment(\.dynamicTypeSize, .accessibility2))
        try await show("8-friends-row-joined", FriendsView())

        server.respond(to: "POST /rest/v1/rpc/roam_list_friend_profiles", status: 200, json: [])
        server.respond(to: "POST \(Self.board)", status: 200, json: json(entries: [entry(1, 60)]))
        await account.refresh(store: store)
        await account.refreshWeeklyBoard(store: store, reload: true)
        try await show("9-no-friends", WeeklyBoardView())

        server.respond(to: "POST \(Self.board)", status: 404, json: ["code": "PGRST202", "message": "Not found"])
        await account.refreshWeeklyBoard(store: store, reload: true)
        try await show("10-unavailable", WeeklyBoardView())
        try await show("11-friends-unavailable", FriendsView())
    }

    // MARK: Helpers

    private func calls(_ path: String) -> [URLRequest] { server.requests.filter { $0.url?.path == path } }

    private func signIn(board: Any?, sharing: Bool = true) async throws {
        server.respond(to: "POST /auth/v1/token", status: 200, json: [
            "access_token": "test-access-token", "refresh_token": "test-refresh-token",
            "token_type": "bearer", "expires_in": 3600,
            "expires_at": Int(Date.now.addingTimeInterval(3600).timeIntervalSince1970), "user": PasswordRecoveryTests.user
        ])
        server.respond(to: "GET /rest/v1/roam_profiles", status: 200, json: [profile(sharing: sharing)])
        server.respond(to: "POST /rest/v1/rpc/roam_list_friend_profiles", status: 200, json: ["sam_reads", "lee"].map {
            ["friendship_id": UUID().uuidString, "friend_id": UUID().uuidString, "display_name": "@\($0)",
             "username": $0, "status": "accepted", "study_seconds": 90_000, "virtual_km": 120.5]
        })
        if let board { server.respond(to: "POST \(Self.board)", status: 200, json: board) }
        let signedIn = await account.signIn(email: "runner@example.com", password: "test-password", importJourney: true, store: store)
        XCTAssertTrue(signedIn, account.errorMessage ?? "")
    }

    private func profile(sharing: Bool) -> [String: Any] {
        ["user_id": Self.me, "display_name": "@runner", "username": "runner",
         "invite_code": UUID().uuidString, "share_progress": sharing]
    }

    private func json(joined: Bool = true, week: String = "2026-12-21", reset: String = "2026-12-28",
                      entries: [[String: Any]] = []) -> [String: Any] {
        ["joined": joined, "week_starts_at": "\(week)T00:00:00+00:00", "resets_at": "\(reset)T00:00:00+00:00", "entries": entries]
    }

    /// Without a name, this is the signed-in person.
    private func entry(_ rank: Int?, _ minutes: Int, _ name: String? = nil) -> [String: Any] {
        ["user_id": name == nil ? Self.me : UUID().uuidString, "username": name ?? "runner",
         "study_minutes": minutes, "rank": rank ?? NSNull()]
    }

    private func show(_ name: String, _ view: some View, dark: Bool = false) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        window.rootViewController = UIHostingController(rootView: NavigationStack { view }
            .environment(store).environment(account).tint(Theme.orange))
        window.makeKeyAndVisible()
        // Long enough for the screen's own refresh to finish, so it can't overlap the next state.
        try await Task.sleep(for: .seconds(0.8))
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        window.isHidden = true
        window.rootViewController = nil
    }
}

private extension RunRecord {
    static func sample(start: Date, end: Date) -> RunRecord {
        RunRecord(startDate: start, endDate: end, plannedKm: 1, distanceKm: 1, paceSecPerKm: 360, path: [],
                  legFrom: "A", legTo: "B", completed: true, distractions: 0, coins: 0)
    }
}
