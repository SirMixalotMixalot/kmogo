import Foundation

enum CrewStatus: String, Codable, Hashable {
    case ready, running, paused, away, finished, left

    var label: String {
        switch self {
        case .ready: "At the starting line"
        case .running: "Studying"
        case .paused: "On a break"
        case .away: "App in background"
        case .finished: "Finished"
        case .left: "Left the run"
        }
    }
}

struct CrewMember: Codable, Equatable, Identifiable {
    var userID: UUID
    var displayName: String
    var status: CrewStatus
    var studySeconds: Double
    var origin: String
    var destination: String
    var updatedAt: Date
    var id: UUID { userID }

    enum CodingKeys: String, CodingKey {
        case userID = "user_id", displayName = "display_name", status, origin, destination
        case studySeconds = "study_seconds", updatedAt = "updated_at"
    }

    func isStale(at now: Date) -> Bool {
        ![.finished, .left].contains(status) && now.timeIntervalSince(updatedAt) > 35
    }

    /// Animate only a short interval between foreground heartbeats. A disconnected
    /// device never looks indefinitely live, and this estimate never awards credit.
    func displaySeconds(at now: Date, session: CrewSession) -> Double {
        let seconds = max(0, studySeconds)
        guard status == .running, now >= session.startsAt else { return seconds }
        let through = min(now, min(session.endsAt, updatedAt.addingTimeInterval(15)))
        return min(session.duration, seconds + max(0, through.timeIntervalSince(updatedAt)))
    }
}

struct CrewSession: Codable, Equatable {
    var id: String
    var hostID: UUID
    var hostName: String
    var startsAt: Date
    var km: Double
    var pace: Int
    var duration: TimeInterval { km * Double(pace) }
    var endsAt: Date { startsAt.addingTimeInterval(duration) }

    enum CodingKeys: String, CodingKey {
        case id, km, pace
        case hostID = "host_id", hostName = "host_name", startsAt = "starts_at"
    }

    func matches(_ invite: GroupInvite) -> Bool {
        id.lowercased() == invite.id.lowercased() && startsAt == invite.start
            && abs(km - invite.km) < 0.000_001 && pace == invite.paceSecPerKm
    }
}

struct CrewSnapshot: Codable, Equatable {
    var session: CrewSession
    var members: [CrewMember]
    var serverNow: Date

    enum CodingKeys: String, CodingKey {
        case session, members
        case serverNow = "server_now"
    }

    /// Confirmed contributions, not the interpolated animation. No team distance
    /// is copied into anybody's personal journey, study minutes, coins or recap.
    var combinedKm: Double {
        members.reduce(0) { $0 + max(0, min(session.duration, $1.studySeconds)) / Double(session.pace) }
    }

    func studyingCount(at now: Date) -> Int {
        guard now >= session.startsAt, now < session.endsAt else { return 0 }
        return members.filter { $0.status == .running && !$0.isStale(at: now) }.count
    }
}

struct CrewUpdate: Encodable {
    var p_id: String
    var p_token: String
    var p_action: String
    var p_status: CrewStatus
    var p_study_seconds: Double
    var p_origin: String
    var p_destination: String
}

/// Kept in the account's local cache until acknowledged, including across a
/// relaunch. A network outage at the finish must not lose the last contribution.
struct CrewFinalContribution: Codable, Equatable {
    var invite: GroupInvite
    var seconds: Double
    var completed: Bool
    var origin: String
    var destination: String
}

/// A small, local recap of known crew contributions. No invite token or goals.
struct CrewAttendance: Codable, Hashable {
    struct Person: Codable, Hashable, Identifiable {
        var id: UUID
        var username: String
        var status: CrewStatus
        var studySeconds: Double

        var resultLabel: String {
            switch status {
            case .finished: "Finished session"
            case .left: "Left early"
            default: "Result not received"
            }
        }
    }

    var sessionID: String
    var capturedAt: Date
    var people: [Person]

    /// Somebody's final result may still arrive.
    var hasUnresolvedResults: Bool {
        // No server roster has been saved yet, so crewmates may be missing altogether.
        capturedAt == .distantPast || people.contains { ![.finished, .left].contains($0.status) }
    }

    init(sessionID: String, capturedAt: Date, people: [Person]) {
        self.sessionID = sessionID
        self.capturedAt = capturedAt
        self.people = people
    }

    init(_ snapshot: CrewSnapshot) {
        sessionID = snapshot.session.id
        capturedAt = snapshot.serverNow
        var seen = Set<UUID>()
        people = snapshot.members.filter { seen.insert($0.userID).inserted }.prefix(12).map { member in
            let name = member.displayName.hasPrefix("@") ? member.displayName : "Roam user"
            return Person(id: member.userID, username: name, status: member.status,
                          studySeconds: max(0, min(snapshot.session.duration, member.studySeconds)))
        }
    }

    func merging(_ newer: CrewAttendance) -> CrewAttendance {
        guard sessionID.lowercased() == newer.sessionID.lowercased(), newer.capturedAt >= capturedAt else { return self }
        var result = newer
        let old = Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0) })
        result.people = newer.people.map { person in
            // A recorded result is final, except that a finish corrects a mistaken early leave.
            guard let previous = old[person.id], [.finished, .left].contains(previous.status),
                  person.status != previous.status, person.status != .finished else { return person }
            return previous
        }
        // Keep known attendees when an account was deleted after the session.
        let present = Set(result.people.map(\.id))
        result.people += people.filter { !present.contains($0.id) }
        return result
    }
}
