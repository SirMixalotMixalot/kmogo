import Foundation

enum StudyPeriod: String, CaseIterable, Identifiable {
    case day = "Day", week = "Week", month = "Month"

    var id: String { rawValue }
    var component: Calendar.Component { self == .day ? .day : self == .week ? .weekOfYear : .month }
    /// How many periods the chart looks back over, including the current one.
    var count: Int { self == .day ? 7 : self == .week ? 8 : 6 }
    var current: String { self == .day ? "Today" : self == .week ? "This week" : "This month" }
    var previous: String { self == .day ? "yesterday" : self == .week ? "last week" : "last month" }
    var span: String { self == .day ? "last 7 days" : self == .week ? "last 8 weeks" : "last 6 months" }
}

struct StudyTotal: Identifiable, Equatable {
    let start: Date
    let seconds: TimeInterval
    var id: Date { start }
}

enum StudyTotals {
    /// Logged study time per period, oldest first, with zeros for periods without any.
    /// A session that crosses midnight counts towards both days. Cheat runs never count.
    static func recent(_ runs: [RunRecord], period: StudyPeriod, now: Date, calendar: Calendar = .current) -> [StudyTotal] {
        guard let current = calendar.dateInterval(of: period.component, for: now) else { return [] }
        let real = runs.filter { $0.cheated != true }
        return (0..<period.count).reversed().compactMap { back in
            guard let day = calendar.date(byAdding: period.component, value: -back, to: current.start),
                  let interval = calendar.dateInterval(of: period.component, for: day) else { return nil }
            let seconds = real.reduce(0.0) { total, run in
                total + max(0, min(run.endDate, interval.end).timeIntervalSince(max(run.startDate, interval.start)))
            }
            return StudyTotal(start: interval.start, seconds: seconds)
        }
    }

    /// An empty period reads "0 min" rather than "0s".
    static func text(_ seconds: TimeInterval) -> String { seconds < 1 ? "0 min" : Fmt.duration(seconds) }

    static func current(_ runs: [RunRecord], period: StudyPeriod, now: Date, calendar: Calendar = .current) -> TimeInterval {
        recent(runs, period: period, now: now, calendar: calendar).last?.seconds ?? 0
    }
}
