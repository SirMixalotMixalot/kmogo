import SwiftUI

struct StudySessionsView: View {
    @Environment(AppStore.self) private var store
    @State private var search = ""
    @State private var filter: SessionHistoryFilter = .all
    @State private var selected: RunRecord?

    private var sections: [SessionHistorySection] {
        SessionHistory.sections(store.state.runs, query: search, filter: filter)
    }

    var body: some View {
        List {
            if store.state.runs.isEmpty {
                ContentUnavailableView("Your story starts with a session", systemImage: "clock.arrow.circlepath",
                    description: Text("Finished and ended-early study runs will appear here. Open any session to export its recap as a PNG."))
            } else {
                Section("Study time") { StudyTotalsView(runs: store.state.runs, now: store.clock()) }
                Section {
                    HStack {
                        StatTile(label: "Sessions", value: "\(store.state.runs.count)")
                        StatTile(label: "Logged study time", value: Fmt.duration(store.totalStudyTime))
                    }
                    Picker("Sessions", selection: $filter) {
                        ForEach(SessionHistoryFilter.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                } footer: {
                    Text("Open a session to review it or share, copy and save its PNG recap. Session history is saved on this device for your account.")
                }
                if sections.isEmpty { ContentUnavailableView.search(text: search) }
                ForEach(sections) { section in
                    Section(section.month.formatted(.dateTime.month(.wide).year())) {
                        ForEach(section.runs) { run in
                            Button { selected = run } label: { StudySessionRow(run: run) }
                                .foregroundStyle(.primary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Study sessions")
        .searchable(text: $search, prompt: "Search routes, dates or group hosts")
        .sheet(item: $selected) { run in
            RunSummaryView(record: store.run(id: run.id) ?? run, isNew: false) { selected = nil }
        }
    }
}

struct StudySessionRow: View {
    let run: RunRecord

    var body: some View {
        HStack(spacing: 12) {
            RouteShape(points: run.path)
                .stroke(Theme.orange, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                .frame(width: 40, height: 40).padding(6)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(Fmt.duration(run.duration)) logged").font(.headline)
                Text(run.routeLabel).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                HStack(spacing: 5) {
                    Text(run.completed ? "Completed" : "Ended early")
                    if run.isGroup { Image(systemName: "person.3.fill").accessibilityLabel("Group run") }
                    Text("· \(Fmt.km(run.distanceKm)) virtual km")
                }.font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 4) {
                Text(run.startDate.formatted(date: .abbreviated, time: .omitted))
                Text(run.startDate.formatted(date: .omitted, time: .shortened))
                Image(systemName: "chevron.right").accessibilityHidden(true)
            }.font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Review this study session and export its PNG recap")
    }
}
