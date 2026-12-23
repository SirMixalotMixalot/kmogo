import Foundation

enum SessionHistoryFilter: String, CaseIterable, Identifiable {
    case all = "All", completed = "Completed", endedEarly = "Ended early"
    var id: String { rawValue }
}

struct SessionHistorySection: Identifiable {
    let month: Date
    let runs: [RunRecord]
    var id: Date { month }
}

enum SessionHistory {
    static func sections(_ runs: [RunRecord], query: String = "", filter: SessionHistoryFilter = .all,
                         calendar: Calendar = .current) -> [SessionHistorySection] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = runs.filter { run in
            guard filter == .all || (filter == .completed ? run.completed : !run.completed) else { return false }
            let searchable = [run.routeLabel, run.groupHost ?? "", run.endPlace ?? "",
                              run.studyGoal ?? "", run.goalOutcome?.title ?? "",
                              run.startDate.formatted(date: .abbreviated, time: .shortened)].joined(separator: " ")
            return term.isEmpty || searchable.localizedStandardContains(term)
        }.sorted { $0.startDate == $1.startDate ? $0.id.uuidString < $1.id.uuidString : $0.startDate > $1.startDate }
        let grouped = Dictionary(grouping: matching) {
            calendar.dateInterval(of: .month, for: $0.startDate)?.start ?? $0.startDate
        }
        return grouped.keys.sorted(by: >).map { SessionHistorySection(month: $0, runs: grouped[$0] ?? []) }
    }
}
