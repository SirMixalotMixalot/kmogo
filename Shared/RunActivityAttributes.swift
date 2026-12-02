import ActivityKit
import Foundation

struct RunActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var startedAt: Date
        var endsAt: Date
        var returnBy: Date?
        var pausedAt: Date?
        var pausedFraction: Double?
        var groupEndsAt: Date?
        var progressStartedAt: Date?
        var progressEndsAt: Date?

        var isPaused: Bool { pausedAt != nil }
        var isPausedSolo: Bool { isPaused && groupEndsAt == nil }
        var countdownPauseTime: Date? { isPausedSolo ? pausedAt : nil }

        var countdown: ClosedRange<Date> {
            let end = returnBy ?? endsAt
            return min(startedAt, end)...end
        }

        var progressInterval: ClosedRange<Date> {
            let start = progressStartedAt ?? startedAt
            let end = progressEndsAt ?? endsAt
            return min(start, end)...end
        }
    }

    var runID: UUID
    var title: String
    var distance: String
}
