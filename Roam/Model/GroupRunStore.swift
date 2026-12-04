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
    private(set) var serverOffset: TimeInterval = 0
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var requestNumber = 0
    @ObservationIgnored private var appliedNumber = 0
    @ObservationIgnored private var pulsing = false
    @ObservationIgnored private let send: (CrewUpdate) async throws -> CrewSnapshot
    @ObservationIgnored private let createSession: (CrewCreate) async throws -> CrewSnapshot

    init(client: SupabaseClient = Backend.client,
         send: ((CrewUpdate) async throws -> CrewSnapshot)? = nil,
         create: ((CrewCreate) async throws -> CrewSnapshot)? = nil) {
        self.send = send ?? { try await client.rpc("roam_group_sync", params: $0).execute().value }
        self.createSession = create ?? { try await client.rpc("roam_group_create", params: $0).execute().value }
    }

    func useAccount(_ id: UUID?) {
        guard userID != id else { return }
        generation = UUID()
        userID = id
        snapshot = nil
        errorMessage = nil
        isBusy = false
        pulsing = false
        serverOffset = 0
    }

    func isJoined(_ invite: GroupInvite) -> Bool {
        guard let snapshot, snapshot.session.matches(invite), let userID else { return false }
        return snapshot.members.contains { $0.userID == userID && $0.status != .left }
    }

    func serverTime(_ now: Date) -> Date { now.addingTimeInterval(serverOffset) }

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
            if generation == version { errorMessage = "Couldn’t create the crew. Check your connection and try again." }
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
            errorMessage = "You already left this crew. Join a new group run for another session."
        }
    }

    func poll(store: AppStore) async {
        guard !pulsing, userID != nil else { return }
        let version = generation
        pulsing = true
        defer { if generation == version { pulsing = false } }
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
        await update(invite, action: "pulse", status: status, seconds: run.elapsed(at: now),
                     origin: store.crewOrigin, destination: store.crewDestination)
    }

    func finish(run: ActiveRun, record: RunRecord?, store: AppStore) async {
        guard let invite = run.group, invite.isSocial, userID != nil else { return }
        // A strict-mode failure may have stopped credit earlier than this callback.
        let seconds = record?.duration ?? run.elapsed(at: store.clock())
        await update(invite, action: "pulse", status: record?.completed == true ? .finished : .left,
                     seconds: seconds, origin: store.crewOrigin, destination: store.crewDestination)
    }

    func leave(_ invite: GroupInvite, store: AppStore) async {
        guard isJoined(invite) else { return }
        await update(invite, action: "leave", status: .left, seconds: 0,
                     origin: store.crewOrigin, destination: store.crewDestination)
    }

    private func update(_ invite: GroupInvite, action: String, status: CrewStatus, seconds: Double,
                        origin: String, destination: String) async {
        guard let token = invite.token else { return }
        let version = generation
        let caller = userID
        requestNumber += 1
        let number = requestNumber
        do {
            let result = try await send(CrewUpdate(p_id: invite.id, p_token: token, p_action: action,
                p_status: status, p_study_seconds: seconds, p_origin: origin, p_destination: destination))
            guard generation == version, userID == caller, number >= appliedNumber else { return }
            guard result.session.matches(invite) else {
                snapshot = nil
                errorMessage = "This invite was changed. Ask the host for the original link."
                return
            }
            appliedNumber = number
            accept(result)
        } catch {
            guard generation == version, number >= appliedNumber else { return }
            errorMessage = action == "join"
                ? "Couldn’t join. The run may be full, finished, or the invite may be invalid. Try again or ask for a new link."
                : "Crew updates are unavailable. Your personal timer still works; we’ll retry while Roam is open."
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
    var crewDestination: String { state.currentLeg?.to.name ?? "Exploring nearby" }
}
