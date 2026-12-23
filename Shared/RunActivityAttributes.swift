import ActivityKit
import Foundation

enum RunActivityOutcome: String, Codable, Hashable {
    case completed, endedEarly

    var symbol: String { self == .completed ? "checkmark.circle.fill" : "stop.circle" }
    var compactTitle: String { self == .completed ? "Done" : "Ended" }
    func title(isGroup: Bool) -> String {
        self == .completed ? (isGroup ? "Group session complete!" : "Session complete!") : "Session ended"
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
        /// When the current Pomodoro study block ends.
        var breakStartsAt: Date?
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
            return isPausedSolo ? breakEndsAt : (returnBy ?? breakStartsAt ?? endsAt)
        }

        /// The system marks the scheduled deadline stale even while the app is
        /// suspended. An earlier strict-mode deadline is never a successful run.
        func displayedOutcome(isStale: Bool) -> RunActivityOutcome? {
            if let outcome { return outcome }
            guard isStale, !isPausedSolo else { return nil }
            if let returnBy, returnBy < endsAt { return .endedEarly }
            if breakStartsAt != nil { return nil }
            return .completed
        }

        var countdown: ClosedRange<Date> {
            let end = returnBy ?? breakStartsAt ?? endsAt
            return min(startedAt, end)...end
        }

        /// Progress to hold still at: a pause, or a study block that ended while Roam was suspended.
        func heldFraction(isStale: Bool) -> Double? {
            if let pausedFraction { return pausedFraction }
            guard isStale, let breakStartsAt else { return nil }
            let interval = progressInterval
            let length = interval.upperBound.timeIntervalSince(interval.lowerBound)
            return length > 0 ? min(1, max(0, breakStartsAt.timeIntervalSince(interval.lowerBound) / length)) : nil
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
