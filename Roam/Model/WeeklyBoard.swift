import Foundation

/// This week's friends-only ranking, as the server returns it.
struct WeeklyBoard: Decodable, Equatable, Sendable {
    struct Entry: Decodable, Equatable, Identifiable, Sendable {
        let id: UUID
        let username: String?
        let studyMinutes: Int
        /// Shared by equal times. Nil until someone has logged a minute this week.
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

    enum CodingKeys: String, CodingKey {
        case joined, entries
        case weekStartsAt = "week_starts_at"
        case resetsAt = "resets_at"
    }
}

struct WeeklyStudyReport: Encodable {
    let p_week_starts_at: Date
    let p_seconds: Int
}

extension AppStore {
    /// Study time from saved runs that falls in a week.
    ///
    /// A saved run covers its start plus the time actually studied, so breaks and an early finish
    /// are already excluded. A run that crosses Monday 00:00 UTC is split there, and only its later
    /// part counts toward the new week. Records don't say when a break happened, so study time is
    /// placed right after the start; a break near the boundary can only move time to the earlier week.
    /// Overlapping or future time (a time-warp cheat, a changed clock) is counted once, up to now.
    func studySeconds(from weekStart: Date, to weekEnd: Date) -> Int {
        let limit = min(clock(), weekEnd)
        var countedThrough = weekStart
        var total: TimeInterval = 0
        for run in state.runs.sorted(by: { $0.startDate < $1.startDate }) {
            let start = max(run.startDate, countedThrough), end = min(run.endDate, limit)
            guard end > start else { continue }
            total += end.timeIntervalSince(start)
            countedThrough = end
        }
        return Int(total)
    }
}
