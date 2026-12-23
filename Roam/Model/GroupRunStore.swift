import Foundation
import Observation
import Supabase

struct CrewCreate: Encodable {
    var p_id: String
    var p_token: String
    var p_starts_at: Date
    var p_km: Double
    var p_pace: Int
    var p_origin: String
    var p_destination: String
}

@MainActor @Observable
final class GroupRunStore {
    private(set) var snapshot: CrewSnapshot?
    private(set) var userID: UUID?
    private(set) var isBusy = false
    private(set) var errorMessage: String?
    /// Unknown until the server has answered once, for example right after a relaunch.
    private(set) var serverOffset: TimeInterval?
    private(set) var historyError: String?
    var signInInvite: GroupInvite?
    private static let historyLifetime: TimeInterval = 7 * 86_400
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var requestNumber = 0
    @ObservationIgnored private var appliedNumber = 0
    @ObservationIgnored private var pulsing = false
    @ObservationIgnored private var historyErrorRun: UUID?
    @ObservationIgnored private let send: (CrewUpdate) async throws -> CrewSnapshot
    @ObservationIgnored private let createSession: (CrewCreate) async throws -> CrewSnapshot
    @ObservationIgnored private let loadHistory: (String) async throws -> CrewSnapshot

    init(client: SupabaseClient = Backend.client,
         send: ((CrewUpdate) async throws -> CrewSnapshot)? = nil,
         create: ((CrewCreate) async throws -> CrewSnapshot)? = nil,
         history: ((String) async throws -> CrewSnapshot)? = nil) {
        self.send = send ?? { try await client.rpc("roam_group_sync", params: $0).execute().value }
        self.createSession = create ?? { try await client.rpc("roam_group_create", params: $0).execute().value }
        self.loadHistory = history ?? { try await client.rpc("roam_group_history", params: ["p_id": $0]).execute().value }
    }

    func useAccount(_ id: UUID?) {
        guard userID != id else { return }
        generation = UUID()
        userID = id
        snapshot = nil
        errorMessage = nil
        isBusy = false
        pulsing = false
        serverOffset = nil
        historyError = nil
        historyErrorRun = nil
    }

    func isJoined(_ invite: GroupInvite) -> Bool {
        guard let snapshot, snapshot.session.matches(invite), let userID else { return false }
        return snapshot.members.contains { $0.userID == userID && $0.status != .left }
    }

    func serverTime(_ now: Date) -> Date { now.addingTimeInterval(serverOffset ?? 0) }

    func create(invite: GroupInvite, userID: UUID, origin: String, destination: String) async -> GroupInvite? {
        useAccount(userID)
        guard let token = invite.token, !isBusy else { return nil }
        isBusy = true
        let version = generation
        defer { if generation == version { isBusy = false } }
        do {
            let result = try await createSession(CrewCreate(p_id: invite.id, p_token: token,
                p_starts_at: invite.start, p_km: invite.km, p_pace: invite.paceSecPerKm,
                p_origin: origin, p_destination: destination))
            guard generation == version, result.session.matches(invite),
                  result.session.hostID == userID else { return nil }
            accept(result)
            var canonical = invite
            canonical.host = result.session.hostName
            return canonical
        } catch {
            guard generation == version else { return nil }
            Diagnostics.record(.crewCreate, error)
            errorMessage = "Couldn’t create the group. Check your connection and try again."
            return nil
        }
    }

    func join(_ invite: GroupInvite, userID: UUID, origin: String, destination: String) async {
        useAccount(userID)
        guard !isBusy else { return }
        isBusy = true
        let version = generation
        defer { if generation == version { isBusy = false } }
        await update(invite, action: "join", status: .ready, seconds: 0,
                     origin: origin, destination: destination)
        if generation == version, snapshot?.session.matches(invite) == true,
           snapshot?.members.first(where: { $0.userID == userID })?.status == .left {
            errorMessage = "You already left this group. Join a new group run for another session."
        }
    }

    func poll(store: AppStore) async {
        guard !pulsing, userID != nil else { return }
        let version = generation
        pulsing = true
        defer { if generation == version { pulsing = false } }
        await flushFinals(store: store)
        guard generation == version else { return }
        if let run = store.state.activeRun, let invite = run.group, invite.isSocial {
            await publish(run: run, store: store)
        } else if let invite = store.lobbyInvite, isJoined(invite) {
            await update(invite, action: "pulse", status: .ready, seconds: 0,
                         origin: store.crewOrigin, destination: store.crewDestination)
        }
    }

    func publish(run: ActiveRun, store: AppStore) async {
        guard let invite = run.group, invite.isSocial, userID != nil else { return }
        let now = store.clock()
        let status: CrewStatus = run.isPaused ? .paused : (run.backgroundedAt == nil ? .running : .away)
        let saved = await update(invite, action: "pulse", status: status, seconds: run.elapsed(at: now),
                     origin: store.crewOrigin, destination: store.crewDestination)
        if saved { cacheAttendance(invite, store: store) }
    }

    func finish(run: ActiveRun, record: RunRecord?, store: AppStore) async {
        guard let invite = run.group, invite.isSocial, userID != nil else { return }
        if store.state.pendingCrewContributions?.contains(where: { $0.invite.id == invite.id }) == true {
            await flushFinals(store: store)
            // Estimated server time runs slightly behind, so an ordinary finish is often held for
            // a moment. Send it as soon as the server's timer ends instead of at the next poll.
            let wait = invite.end.timeIntervalSince(serverTime(store.clock()))
            guard wait > 0, wait <= 60,
                  store.state.pendingCrewContributions?.contains(where: { $0.invite.id == invite.id }) == true
            else { return }
            do { try await Task.sleep(for: .seconds(wait + 0.1)) } catch { return }
            await flushFinals(store: store)
            return
        }
        // A strict-mode failure may have stopped credit earlier than this callback.
        let seconds = record?.duration ?? run.elapsed(at: store.clock())
        await update(invite, action: "pulse", status: record?.completed == true ? .finished : .left,
                     seconds: seconds, origin: store.crewOrigin, destination: store.crewDestination)
    }

    private func flushFinals(store: AppStore) async {
        let version = generation
        let accountID = store.accountID
        for final in store.state.pendingCrewContributions ?? [] {
            if final.invite.end.addingTimeInterval(86_400) < store.clock() {
                store.state.pendingCrewContributions?.removeAll { $0 == final }
                continue
            }
            // The server treats a finish before its own end time as an early leave, and that
            // can't be undone. When this phone's clock runs fast, wait for the server to catch up.
            if final.completed, serverOffset == nil {
                let answered = await update(final.invite, action: "pulse", status: .running, seconds: final.seconds,
                                            origin: final.origin, destination: final.destination)
                guard generation == version, store.accountID == accountID else { return }
                guard answered else { break }
            }
            if final.completed, serverTime(store.clock()) < final.invite.end { continue }
            let acknowledged = await update(final.invite, action: "pulse",
                status: final.completed ? .finished : .left, seconds: final.seconds,
                origin: final.origin, destination: final.destination)
            guard generation == version, store.accountID == accountID else { return }
            if acknowledged { store.state.pendingCrewContributions?.removeAll { $0 == final } }
            else { break }
            cacheAttendance(final.invite, store: store)
        }
    }

    private func cacheAttendance(_ invite: GroupInvite, store: AppStore) {
        guard store.accountID == userID, let snapshot, snapshot.session.matches(invite) else { return }
        let attendance = CrewAttendance(snapshot)
        if store.state.activeRun?.group?.id == invite.id { store.saveCrewAttendance(attendance) }
        else if let record = store.state.runs.first(where: { $0.groupID == invite.id }) {
            store.saveCrewAttendance(attendance, for: record.id)
        }
    }

    func refreshHistory(for record: RunRecord, store: AppStore) async {
        // Another session's error must not show here, but a retry keeps its own until it succeeds.
        if historyErrorRun != record.id { historyError = nil }
        // Timer-only invites never had a server crew, and crews are deleted after seven days.
        guard let id = record.groupID, UUID(uuidString: id) != nil,
              store.clock().timeIntervalSince(record.endDate) < Self.historyLifetime,
              let userID, store.accountID == userID else {
            historyError = nil
            return
        }
        let version = generation
        do {
            let result = try await loadHistory(id)
            guard generation == version, store.accountID == userID,
                  result.session.id.lowercased() == id.lowercased() else { return }
            store.saveCrewAttendance(CrewAttendance(result), for: record.id)
            historyError = nil
        } catch {
            guard generation == version, !Task.isCancelled else { return }
            Diagnostics.record(.crewHistory, error)
            historyErrorRun = record.id
            historyError = "Couldn’t refresh the group. Saved participants are still available; older groups may no longer be on the server."
        }
    }

    /// Keeps a just-finished recap up to date while crewmates' results arrive.
    func followResults(for recordID: UUID, store: AppStore) async {
        for attempt in 0..<12 {
            if attempt > 0 {
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
            }
            guard let record = store.run(id: recordID) else { return }
            if attempt > 0, record.crewAttendance?.hasUnresolvedResults != true { return }
            await refreshHistory(for: record, store: store)
        }
    }

    func leave(_ invite: GroupInvite, store: AppStore) async {
        guard isJoined(invite) else { return }
        await update(invite, action: "leave", status: .left, seconds: 0,
                     origin: store.crewOrigin, destination: store.crewDestination)
    }

    @discardableResult
    private func update(_ invite: GroupInvite, action: String, status: CrewStatus, seconds: Double,
                        origin: String, destination: String) async -> Bool {
        guard let token = invite.token else { return false }
        let version = generation
        let caller = userID
        requestNumber += 1
        let number = requestNumber
        do {
            let result = try await send(CrewUpdate(p_id: invite.id, p_token: token, p_action: action,
                p_status: status, p_study_seconds: seconds, p_origin: origin, p_destination: destination))
            guard generation == version, userID == caller, number >= appliedNumber else { return false }
            guard result.session.matches(invite) else {
                snapshot = nil
                errorMessage = "This invite was changed. Ask the host for the original link."
                return false
            }
            appliedNumber = number
            accept(result)
            return true
        } catch {
            guard generation == version, number >= appliedNumber else { return false }
            Diagnostics.record(action == "join" ? .crewJoin : action == "leave" ? .crewLeave : .crewUpdate, error)
            errorMessage = action == "join"
                ? "Couldn’t join. The run may be full, finished, or the invite may be invalid. Try again or ask for a new link."
                : "Group updates are unavailable. Your personal timer still works; we’ll retry while Roam is open."
            return false
        }
    }

    private func accept(_ result: CrewSnapshot) {
        snapshot = result
        serverOffset = result.serverNow.timeIntervalSinceNow
        errorMessage = nil
    }
}

extension AppStore {
    var crewOrigin: String { state.currentLeg?.from.name ?? state.currentCity?.name ?? "On a journey" }
    var crewDestination: String { state.currentLeg?.to.name ?? "Choose a destination" }
}
