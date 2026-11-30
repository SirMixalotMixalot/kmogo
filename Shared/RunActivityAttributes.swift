import ActivityKit
import Foundation

struct RunActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var startedAt: Date
        var endsAt: Date
        var returnBy: Date?

        var countdown: ClosedRange<Date> {
            let end = returnBy ?? endsAt
            return min(startedAt, end)...end
        }
    }

    var runID: UUID
    var title: String
    var distance: String
}
