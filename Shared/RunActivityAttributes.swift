import ActivityKit
import Foundation

enum RunActivityOutcome: String, Codable, Hashable {
    case completed, endedEarly

    var symbol: String { self == .completed ? "checkmark.circle.fill" : "stop.circle" }
    var compactTitle: String { self == .completed ? "Done" : "Ended" }
    func title(isGroup: Bool) -> String {
        self == .completed ? (isGroup ? "Group run complete!" : "Run complete!") : "Run ended"
    }
    var message: String {
        self == .completed ? "Nice work. Take a breather." : "Open Roam to review your time."
    }
}

struct RunActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var startedAt: Date
        var endsAt: Date
        var returnBy: Date?
        var pausedAt: Date?
        var pausedFraction: Double?
        var breakEndsAt: Date?
        var groupEndsAt: Date?
        var progressStartedAt: Date?
        var progressEndsAt: Date?
        var outcome: RunActivityOutcome?
        var finalSummary: String?

        var isPaused: Bool { pausedAt != nil }
        var isPausedSolo: Bool { isPaused && groupEndsAt == nil }
        var countdownPauseTime: Date? { isPausedSolo ? pausedAt : nil }

        var staleDate: Date? {
            if outcome != nil { return nil }
            return isPausedSolo ? breakEndsAt : (returnBy ?? endsAt)
        }

        /// The system marks the scheduled deadline stale even while the app is
        /// suspended. An earlier strict-mode deadline is never a successful run.
        func displayedOutcome(isStale: Bool) -> RunActivityOutcome? {
            if let outcome { return outcome }
            guard isStale, !isPausedSolo else { return nil }
            if let returnBy, returnBy < endsAt { return .endedEarly }
            return .completed
        }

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
