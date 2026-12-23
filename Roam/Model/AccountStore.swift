import Foundation
import Observation
import Supabase

@MainActor
@Observable
final class AccountStore {
    private(set) var session: Session?
    private(set) var profile: CloudProfile?
    private(set) var friends: [RoamFriend] = []
    enum WeeklyBoardProblem { case unavailable, failed }
    private(set) var weeklyBoard: WeeklyBoard?
    /// Kept apart from `errorMessage`: the board must never get in the way of friends or progress.
    private(set) var weeklyBoardProblem: WeeklyBoardProblem?
    /// The board of everyone in Roam who chose to join it. Loaded only while it's on screen, and not
    /// kept in step with `weeklyBoard`: either can fail without affecting the other.
    private(set) var everyoneBoard: WeeklyBoard?
    private(set) var everyoneProblem: WeeklyBoardProblem?
    private(set) var isRestoring = true
    private(set) var isBusy = false
    private(set) var isOpeningRecoveryLink = false
    private(set) var isRecoveringPassword = false
    private(set) var passwordUpdated = false
    private(set) var journeyError: String?
    var recoveryLinkError: String?
    var errorMessage: String?
    var notice: String?
    var authenticationAlert: AccountAlert?
    /// The last sign-in was refused because the email isn't confirmed yet.
    private(set) var needsEmailConfirmation = false

    @ObservationIgnored private let client: SupabaseClient
    @ObservationIgnored private var observing = false
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private var importGuestProgress = false
    @ObservationIgnored private var lastSnapshot: ProgressSnapshot?
    @ObservationIgnored private var boardTask: Task<Void, Never>?
    @ObservationIgnored private var boardNeedsReload = false
    /// Changes when someone joins, leaves or switches account, so an older response is dropped.
    @ObservationIgnored private var boardVersion = 0
    /// The same for Everyone, and also changed by each load, so only the latest answer is shown.
    @ObservationIgnored private var everyoneVersion = 0
    /// The last study time sent, and the minutes the server showed for this person afterwards. Those can
    /// be higher (another device) or lower (trimmed), so they're compared with the board, not with ours.
    @ObservationIgnored private var lastReport: (sent: WeeklyStudyReport, shown: Int)?

    init(client: SupabaseClient = Backend.client) {
        self.client = client
    }

    func observeAuth(store: AppStore) async {
        guard !observing else { return }
        observing = true
        defer { observing = false }
        for await (event, currentSession) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            // Signed out by the server, not by this person.
            if event == .signedOut, session != nil, !isBusy { Diagnostics.record(.session, .sessionEnded) }
            do {
                if event == .passwordRecovery, currentSession != nil {
                    isRecoveringPassword = true
                    passwordUpdated = false
                }
                try apply(currentSession, store: store)
                if currentSession != nil { await refresh(store: store) }
            } catch {
                errorMessage = error.localizedDescription
                isRestoring = false
            }
        }
    }

    private func apply(_ nextSession: Session?, store: AppStore) throws {
        if store.accountID != nextSession?.user.id {
            // A session can also expire or be revoked while a run is active.
            if store.state.activeRun != nil { store.finishRun(completed: false) }
            do {
                try store.useAccount(nextSession?.user.id, importGuestProgress: importGuestProgress)
            } catch {
                Diagnostics.record(.openJourney, error)
                session = nextSession
                profile = nil
                friends = []
                replaceWeeklyBoard(nil)
                replaceEveryoneBoard(nil)
                journeyError = error.localizedDescription
                isRestoring = false
                throw error
            }
            importGuestProgress = false
            profile = nil
            friends = []
            lastSnapshot = nil
            replaceWeeklyBoard(nil)
            replaceEveryoneBoard(nil)
        }
        session = nextSession
        if nextSession == nil {
            isRecoveringPassword = false
            passwordUpdated = false
        }
        journeyError = nil
        isRestoring = false
    }

    func retryJourney(store: AppStore) async {
        await perform {
            try apply(session, store: store)
            await refresh(store: store)
        }
    }

    @discardableResult
    func signIn(email: String, password: String, importJourney: Bool, store: AppStore) async -> Bool {
        await perform(.signIn, failureTitle: "Couldn’t sign in") {
            importGuestProgress = importJourney
            let result = try await client.auth.signIn(email: email, password: password)
            try apply(result, store: store)
            await refresh(store: store)
        }
    }

    @discardableResult
    func signUp(email: String, password: String, username: String, importJourney: Bool, store: AppStore) async -> Bool {
        await perform(.signUp, failureTitle: "Couldn’t create account") {
            let handle = RoamUsername.normalized(username)
            guard RoamUsername.isValid(handle) else { throw AccountError.invalidUsername }
            let available: Bool = try await client.rpc("roam_username_available", params: ["p_username": handle]).execute().value
            guard available else { throw AccountError.usernameTaken }
            importGuestProgress = importJourney
            let result = try await client.auth.signUp(
                email: email, password: password, data: ["roam_username": .string(handle)]
            )
            if let resultSession = result.session {
                try apply(resultSession, store: store)
                await refresh(store: store)
            } else {
                importGuestProgress = false
                notice = "Check your email to confirm your account, then return here to sign in."
            }
        }
    }

    /// A lost or expired confirmation email must not strand the username it reserved.
    @discardableResult
    func resendConfirmation(email: String) async -> Bool {
        let wasNeeded = needsEmailConfirmation
        let sent = await perform(.resendConfirmation) {
            let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !address.isEmpty else { throw AccountError.emailRequired }
            try await client.auth.resend(email: address, type: .signup)
            needsEmailConfirmation = true
            notice = "If this account still needs confirming, we sent a new email. Check your spam folder too."
        }
        // Keep offering the button after a rate limit or a dropped connection.
        if !sent, wasNeeded { needsEmailConfirmation = true }
        return sent
    }

    func signOut(store: AppStore) async {
        await perform(.signOut) {
            try await client.auth.signOut(scope: .local)
            try apply(nil, store: store)
        }
    }

    /// Permanently deletes the signed-in account on the server, then signs out and removes
    /// that account's journey from this device. The guest journey is left untouched.
    @discardableResult
    func deleteAccount(store: AppStore) async -> Bool {
        await perform(.deleteAccount) {
            guard let userID = session?.user.id else { throw AccountError.signInRequired }
            try await client.rpc("roam_delete_account").execute()
            // The server already revoked every session; a failed logout call must not block cleanup.
            try? await client.auth.signOut(scope: .local)
            try apply(nil, store: store)
            store.removeAccountCache(for: userID)
            notice = "Your account and its data have been deleted."
        }
    }

    @discardableResult
    func requestPasswordReset(email: String) async -> Bool {
        await perform(.requestPasswordReset) {
            let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !address.isEmpty else { throw AccountError.emailRequired }
            try await client.auth.resetPasswordForEmail(address, redirectTo: AccountRecovery.redirectURL)
            notice = "If an account exists for this email, we sent a reset link. Open it on this iPhone to choose a new password."
        }
    }

    func openPasswordRecovery(_ url: URL, store: AppStore) async {
        guard AccountRecovery.isCallback(url), !isOpeningRecoveryLink else { return }
        isOpeningRecoveryLink = true
        recoveryLinkError = nil
        errorMessage = nil
        notice = nil
        defer { isOpeningRecoveryLink = false }
        do {
            // The SDK exchanges the code with the verifier saved when this device requested the email.
            // A callback URL alone never authorizes a password change.
            let recoveredSession = try await client.auth.session(from: url)
            try apply(recoveredSession, store: store)
            passwordUpdated = false
            isRecoveringPassword = true
        } catch {
            if journeyError == nil { Diagnostics.record(.openResetLink, error) }
            // SDK errors may include the callback URL; don't display codes or tokens in the UI.
            recoveryLinkError = "This reset link could not be verified. It may have expired, already been used, or been requested on another device. Request a new link in Roam and open it on the same iPhone."
        }
    }

    @discardableResult
    func updateRecoveredPassword(_ password: String, confirmation: String) async -> Bool {
        await perform(.updatePassword) {
            guard isRecoveringPassword, session != nil, !passwordUpdated else {
                throw AccountError.recoveryRequired
            }
            guard password.count >= AccountRecovery.minimumPasswordLength else {
                throw AccountError.passwordTooShort
            }
            guard password == confirmation else { throw AccountError.passwordMismatch }
            try await client.auth.update(user: UserAttributes(password: password))
            passwordUpdated = true
        }
    }

    func finishPasswordRecovery() {
        guard passwordUpdated else { return }
        isRecoveringPassword = false
        passwordUpdated = false
    }

    func refresh(store: AppStore) async {
        await refreshFriends(store: store)
        await refreshWeeklyBoard(store: store)
    }

    private func refreshFriends(store: AppStore) async {
        guard !refreshing, let user = session?.user, store.accountID == user.id else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            var rows: [CloudProfile] = try await client.from("roam_profiles")
                .select().eq("user_id", value: user.id.uuidString).execute().value
            if rows.isEmpty {
                // Concurrent first sign-ins retain the existing profile and sharing choice.
                try await client.from("roam_profiles").upsert(
                    ["user_id": user.id.uuidString, "display_name": "Roam user"],
                    onConflict: "user_id", ignoreDuplicates: true
                ).execute()
                rows = try await client.from("roam_profiles")
                    .select().eq("user_id", value: user.id.uuidString).execute().value
            }
            guard session?.user.id == user.id else { return }
            guard let row = rows.first else { throw AccountError.profileUnavailable }
            profile = row
            store.publicUsername = row.username

            // Publish the current device's virtual journey. Whole-journey sync is separate.
            if store.state.profile != nil {
                let snapshot = store.progressSnapshot(userID: user.id, at: .now)
                if snapshot != lastSnapshot {
                    try await client.from("roam_progress").upsert(snapshot, onConflict: "user_id").execute()
                    guard session?.user.id == user.id else { return }
                    lastSnapshot = snapshot
                }
            } else if lastSnapshot != nil {
                try await client.from("roam_progress").delete()
                    .eq("user_id", value: user.id.uuidString).execute()
                guard session?.user.id == user.id else { return }
                lastSnapshot = nil
            }

            let updatedFriends: [RoamFriend] = try await client.rpc("roam_list_friend_profiles").execute().value
            guard session?.user.id == user.id else { return }
            friends = updatedFriends.sorted {
                $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
            }
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            guard session?.user.id == user.id else { return }
            Diagnostics.record(.refreshAccount, error)
            errorMessage = error.localizedDescription
        }
    }

    /// Loads the board and reports this device's study time, if this person has joined. Normally this
    /// only calls the server when there is something to report; `reload` also fetches friends' latest.
    func refreshWeeklyBoard(store: AppStore, reload: Bool = false) async {
        guard session != nil, reload || weeklyBoardProblem != .unavailable else { return }
        if reload { boardNeedsReload = true }
        // One shared task, so a screen closing can't cancel work another caller is waiting for.
        // It goes round again if a reload was requested or the board was replaced meanwhile.
        let task = boardTask ?? Task {
            var version: Int
            repeat {
                version = boardVersion
                let reload = boardNeedsReload
                boardNeedsReload = false
                await loadWeeklyBoard(store: store, reload: reload)
            } while boardNeedsReload || version != boardVersion
            boardTask = nil
        }
        boardTask = task
        await task.value
    }

    private func loadWeeklyBoard(store: AppStore, reload: Bool) async {
        guard let userID = session?.user.id, store.accountID == userID else { return }
        let version = boardVersion
        do {
            var board = weeklyBoard
            if let loaded = board, !reload, weeklyBoardProblem == nil, store.clock() < loaded.resetsAt {
                // Still current.
            } else {
                let latest: WeeklyBoard = try await client.rpc("roam_weekly_board").execute().value
                guard version == boardVersion else { return }
                weeklyBoard = latest
                board = latest
            }
            if let board, board.joined {
                let report = WeeklyStudyReport(userID: userID, weekStartsAt: board.weekStartsAt,
                    seconds: store.studySeconds(from: board.weekStartsAt, to: board.resetsAt))
                let shown = board.minutes(for: userID)
                // Send new study time, or the same again if the server has since lost what it accepted,
                // for example because this person left and rejoined on another phone.
                if report.p_seconds > 0, report != lastReport?.sent || shown < lastReport?.shown ?? 0 {
                    do {
                        let latest: WeeklyBoard = try await client.rpc("roam_report_weekly_study", params: report).execute().value
                        guard version == boardVersion else { return }
                        weeklyBoard = latest
                        lastReport = latest.joined ? (report, latest.minutes(for: userID)) : nil
                    } catch let error as PostgrestError where error.code == "22023" {
                        // Refused as impossible. Sending the same number again won't help.
                        if version == boardVersion { lastReport = (report, shown) }
                        throw error
                    }
                }
            } else {
                lastReport = nil
            }
            weeklyBoardProblem = nil
        } catch {
            guard version == boardVersion else { return }
            Diagnostics.record(.weeklyBoard, error)
            weeklyBoardProblem = DiagnosticReason(error) == .backendMismatch ? .unavailable : .failed
        }
    }

    @discardableResult
    func setWeeklyBoard(joined: Bool, store: AppStore) async -> Bool {
        await perform(.weeklyBoard) {
            guard let userID = session?.user.id else { throw AccountError.signInRequired }
            boardVersion += 1
            let board: WeeklyBoard
            do {
                board = try await client.rpc("roam_set_weekly_board",
                    params: WeeklyBoardChoice(p_user_id: userID, p_joined: joined)).execute().value
            } catch {
                guard session?.user.id == userID else { throw error }
                // If only the answer was lost, the next refresh asks the server which way it went.
                weeklyBoardProblem = .failed
                guard error is PostgrestError else { throw error }
                Diagnostics.record(.weeklyBoard, error)
                throw AccountError.weeklyBoardFailed
            }
            guard session?.user.id == userID else { return }
            replaceWeeklyBoard(board)
            // Leaving this board leaves Everyone too, so the same empty answer describes both.
            if !joined { replaceEveryoneBoard(board) }
            await refreshWeeklyBoard(store: store)
        }
    }

    private func replaceWeeklyBoard(_ board: WeeklyBoard?) {
        boardVersion += 1
        weeklyBoard = board
        weeklyBoardProblem = nil
        lastReport = nil
    }

    /// Call only when Everyone is on screen or pulled to refresh.
    func refreshEveryoneBoard(store: AppStore) async {
        // Its own task, so a screen closing or redrawing can't leave it half loaded.
        await Task {
            // Study time is reported through the friends board. Send any that is waiting first.
            await refreshWeeklyBoard(store: store)
            await loadEveryoneBoard()
        }.value
    }

    private func loadEveryoneBoard() async {
        guard session != nil else { return }
        everyoneVersion += 1
        let version = everyoneVersion
        do {
            let latest: WeeklyBoard = try await client.rpc("roam_weekly_everyone").execute().value
            guard version == everyoneVersion else { return }
            everyoneBoard = latest
            everyoneProblem = nil
        } catch {
            guard version == everyoneVersion else { return }
            Diagnostics.record(.weeklyBoard, error)
            everyoneProblem = DiagnosticReason(error) == .backendMismatch ? .unavailable : .failed
        }
    }

    /// Joining Everyone also joins the friends board. Leaving it doesn't leave that one.
    @discardableResult
    func setEveryoneBoard(joined: Bool, store: AppStore) async -> Bool {
        await changeEveryoneBoard(store: store) { userID in
            try await client.rpc("roam_set_weekly_everyone",
                params: WeeklyBoardChoice(p_user_id: userID, p_joined: joined)).execute().value
        } refused: { $0.code == "P0001" ? .removedFromEveryone : .weeklyBoardFailed }
        done: {
            guard joined else { return }
            // Reports this week's time, which Everyone then shows.
            await refreshWeeklyBoard(store: store, reload: true)
            await loadEveryoneBoard()
        }
    }

    /// Hides this person and the signed-in one from each other on Everyone. Friendship isn't affected.
    @discardableResult
    func hideAndReport(_ entry: WeeklyBoard.Entry, store: AppStore) async -> Bool {
        await changeEveryoneBoard(store: store) { _ in
            try await client.rpc("roam_hide_and_report", params: ["p_user_id": entry.id.uuidString]).execute().value
        } refused: {
            switch $0.code {
            case "P0001": .tooManyReports
            case "22023": .notOnEveryone
            default: .weeklyBoardFailed
            }
        } done: {
            notice = "Reported. You and \(entry.publicName) no longer see each other on Everyone."
        }
    }

    private func changeEveryoneBoard(store: AppStore, _ change: (UUID) async throws -> WeeklyBoard,
                                     refused: (PostgrestError) -> AccountError, done: () async -> Void) async -> Bool {
        await perform(.weeklyBoard) {
            guard let userID = session?.user.id else { throw AccountError.signInRequired }
            everyoneVersion += 1
            let board: WeeklyBoard
            do {
                board = try await change(userID)
            } catch {
                guard session?.user.id == userID else { throw error }
                guard let refusal = error as? PostgrestError else {
                    // The answer was lost, so nobody here knows which way it went. Ask again
                    // instead of still showing the old choice.
                    replaceEveryoneBoard(nil)
                    everyoneProblem = .failed
                    throw error
                }
                Diagnostics.record(.weeklyBoard, refusal)
                throw refused(refusal)
            }
            guard session?.user.id == userID else { return }
            replaceEveryoneBoard(board)
            await done()
        }
    }

    private func replaceEveryoneBoard(_ board: WeeklyBoard?) {
        everyoneVersion += 1
        everyoneBoard = board
        everyoneProblem = nil
    }

    func setSharing(_ enabled: Bool, store: AppStore) async {
        await perform(.updateSharing) {
            guard let userID = session?.user.id else { return }
            let updated: CloudProfile = try await client.from("roam_profiles")
                .update(["share_progress": enabled]).eq("user_id", value: userID.uuidString)
                .select().single().execute().value
            guard session?.user.id == userID else { return }
            profile = updated
            await refresh(store: store)
        }
    }

    func requestFriend(code: String, store: AppStore) async {
        await perform(.friendRequest) {
            guard let inviteCode = UUID(uuidString: code.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                throw AccountError.invalidInvite
            }
            try await client.rpc("roam_request_friend", params: ["p_invite_code": inviteCode.uuidString]).execute()
            notice = "Friend request sent."
            await refresh(store: store)
        }
    }

    @discardableResult
    func setUsername(_ value: String, store: AppStore) async -> Bool {
        await perform(.setUsername) {
            guard session != nil else { throw AccountError.signInRequired }
            let username = RoamUsername.normalized(value)
            guard RoamUsername.isValid(username) else { throw AccountError.invalidUsername }
            do {
                try await client.rpc("roam_set_username", params: ["p_username": username]).execute()
            } catch let error as PostgrestError where error.code == "23505" {
                throw AccountError.usernameTaken
            }
            // The save succeeded; don't depend on a refresh that may be busy or offline.
            if profile?.userID == session?.user.id { profile?.username = username }
            store.publicUsername = username
            await refresh(store: store)
        }
    }

    func searchProfiles(_ query: String) async throws -> [RoamPublicProfile] {
        guard session != nil else { throw AccountError.signInRequired }
        let query = RoamUsername.normalized(query)
        guard RoamUsername.canSearch(query) else { return [] }
        return try await client.rpc("roam_search_profiles", params: ["p_query": query]).execute().value
    }

    func publicProfile(username: String) async throws -> RoamPublicProfile? {
        guard session != nil else { throw AccountError.signInRequired }
        let username = RoamUsername.normalized(username)
        guard RoamUsername.isValid(username) else { return nil }
        let profiles: [RoamPublicProfile] = try await client.rpc(
            "roam_get_profile", params: ["p_username": username]
        ).execute().value
        return profiles.first
    }

    func friendPassport(username: String) async throws -> FriendPassport? {
        guard let userID = session?.user.id else { throw AccountError.signInRequired }
        let username = RoamUsername.normalized(username)
        guard RoamUsername.isValid(username) else { return nil }
        let rows: [FriendPassport] = try await client.rpc(
            "roam_get_passport", params: ["p_username": username]
        ).execute().value
        guard session?.user.id == userID else { throw CancellationError() }
        return rows.first
    }

    func friendPassport(userID: UUID) async throws -> FriendPassport? {
        guard let viewer = session?.user.id else { throw AccountError.signInRequired }
        let rows: [FriendPassport] = try await client.rpc(
            "roam_get_passport", params: ["p_user_id": userID.uuidString]
        ).execute().value
        guard session?.user.id == viewer else { throw CancellationError() }
        return rows.first
    }

    @discardableResult
    func requestFriend(username: String, store: AppStore) async -> Bool {
        await perform(.friendRequest) {
            guard session != nil else { throw AccountError.signInRequired }
            let username = RoamUsername.normalized(username)
            guard RoamUsername.isValid(username) else { throw AccountError.invalidUsername }
            try await client.rpc("roam_request_friend_by_username", params: ["p_username": username]).execute()
            await refresh(store: store)
            notice = "Friend request sent."
        }
    }

    @discardableResult
    func accept(_ friend: RoamFriend, store: AppStore) async -> Bool {
        await acceptFriendship(friend.id, store: store)
    }

    @discardableResult
    func acceptFriendship(_ id: UUID, store: AppStore) async -> Bool {
        await perform(.friendRequest) {
            let accepted: Bool = try await client.rpc(
                "roam_accept_friend", params: ["p_friendship_id": id.uuidString]
            ).execute().value
            guard accepted else { throw AccountError.requestChanged }
            boardNeedsReload = true
            await refresh(store: store)
        }
    }

    @discardableResult
    func remove(_ friend: RoamFriend, store: AppStore) async -> Bool {
        await removeFriendship(friend.id, store: store)
    }

    @discardableResult
    func removeFriendship(_ id: UUID, store: AppStore) async -> Bool {
        await perform(.friendRequest) {
            let removed: Bool = try await client.rpc(
                "roam_remove_friend", params: ["p_friendship_id": id.uuidString]
            ).execute().value
            guard removed else { throw AccountError.requestChanged }
            boardNeedsReload = true
            friends.removeAll { $0.id == id }
            await refresh(store: store)
        }
    }

    @discardableResult
    private func perform(_ operation: DiagnosticOperation? = nil, failureTitle: String? = nil,
                         _ action: () async throws -> Void) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        errorMessage = nil
        notice = nil
        if failureTitle != nil { authenticationAlert = nil }
        needsEmailConfirmation = false
        defer { isBusy = false }
        do {
            try await action()
            return true
        } catch {
            // Roam's own checks, such as a mistyped password confirmation, aren't failures.
            // An unreadable journey is already recorded as that, and isn't a sign-in problem.
            if let operation, !(error is AccountError), journeyError == nil { Diagnostics.record(operation, error) }
            importGuestProgress = false
            let message = AccountMessages.message(for: error)
            needsEmailConfirmation = (error as? AuthError)?.errorCode == .emailNotConfirmed
            errorMessage = message
            if let failureTitle { authenticationAlert = AccountAlert(title: failureTitle, message: message) }
            return false
        }
    }

    private func cleanName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return String((trimmed.isEmpty ? "Runner" : trimmed).prefix(40))
    }

    private enum AccountError: LocalizedError {
        case profileUnavailable, invalidInvite, requestChanged
        case emailRequired, recoveryRequired, passwordTooShort, passwordMismatch
        case signInRequired, invalidUsername, usernameTaken, weeklyBoardFailed
        case removedFromEveryone, notOnEveryone, tooManyReports

        var errorDescription: String? {
            switch self {
            case .profileUnavailable: "Your profile could not be loaded. Pull down to try again."
            case .invalidInvite: "Paste the full friend code shared by your friend."
            case .requestChanged: "This friend request has changed. Pull down to refresh."
            case .emailRequired: "Enter your account’s email address."
            case .recoveryRequired: "Open a valid password reset link before choosing a new password."
            case .passwordTooShort: "Use at least \(AccountRecovery.minimumPasswordLength) characters for your password."
            case .passwordMismatch: "Your passwords don’t match."
            case .signInRequired: "Sign in to find and add friends."
            case .invalidUsername: "Use 3–20 lowercase letters, numbers, or underscores. Start with a letter or number."
            case .usernameTaken: "That username is already taken. Try another one."
            case .weeklyBoardFailed: "Couldn’t update the weekly board. Please try again."
            case .removedFromEveryone: "This account can’t join Everyone. The friends board still works."
            case .notOnEveryone: "They’re no longer on Everyone. Pull down to refresh."
            case .tooManyReports: "You’ve reported a lot of people today. Try again tomorrow."
            }
        }
    }
}
