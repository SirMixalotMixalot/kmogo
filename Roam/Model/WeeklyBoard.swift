import Foundation

/// This week's ranking of friends, or of everyone who chose to join, as the server returns it.
struct WeeklyBoard: Decodable, Equatable, Sendable {
    struct Entry: Decodable, Equatable, Identifiable, Sendable {
        let id: UUID
        let username: String?
        let studyMinutes: Int
        /// Shared by equal times. Nil until someone has logged a minute this week. On Everyone, also nil
        /// for this person's own entry while their time is too high to be shown to others.
        let rank: Int?

        var publicName: String { username.map { "@\($0)" } ?? "Roam user" }

        enum CodingKeys: String, CodingKey {
            case id = "user_id", username, rank
            case studyMinutes = "study_minutes"
        }
    }

    let joined: Bool
    /// Monday 00:00 UTC, and the Monday after it.
    let weekStartsAt: Date
    let resetsAt: Date
    let entries: [Entry]

    func minutes(for userID: UUID) -> Int { entries.first { $0.id == userID }?.studyMinutes ?? 0 }

    enum CodingKeys: String, CodingKey {
        case joined, entries
        case weekStartsAt = "week_starts_at"
        case resetsAt = "resets_at"
    }
}

/// The server refuses a request whose account isn't the one signed in when it arrives, so an
/// account switch can't put one person's time or choice on another's board.
struct WeeklyBoardChoice: Encodable {
    let p_user_id: UUID
    let p_joined: Bool
}

struct WeeklyStudyReport: Encodable, Equatable {
    let p_user_id: UUID
    /// The week's Monday as a UTC calendar date, for example "2026-12-21". The SDK sends a `Date`
    /// without its time zone, which the database would read in its own.
    let p_week: String
    let p_seconds: Int

    init(userID: UUID, weekStartsAt: Date, seconds: Int) {
        p_user_id = userID
        p_week = weekStartsAt.formatted(Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day())
        p_seconds = seconds
    }
}

extension AppStore {
    /// Study time from saved runs that falls in a week.
    ///
    /// A saved run covers its start plus the time actually studied, so breaks and an early finish
    /// are already excluded. A run that crosses Monday 00:00 UTC is split there, and only its later
    /// part counts toward the new week. Records don't say when a break happened, so study time is
    /// placed right after the start; a break near the boundary can only move time to the earlier week.
    /// Cheat runs never count. Overlapping time, such as after a clock change, counts once, up to now.
    func studySeconds(from weekStart: Date, to weekEnd: Date) -> Int {
        let limit = min(clock(), weekEnd)
        var countedThrough = weekStart
        var total: TimeInterval = 0
        for run in state.runs.filter({ $0.cheated != true }).sorted(by: { $0.startDate < $1.startDate }) {
            let start = max(run.startDate, countedThrough), end = min(run.endDate, limit)
            guard end > start else { continue }
            total += end.timeIntervalSince(start)
            countedThrough = end
        }
        return Int(total)
    }
}
