import SwiftUI

struct StudySessionsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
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
                    let tiles = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout())
                    tiles {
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
                            Button { selected = run } label: { StudySessionRow(run: run, showsGoal: true) }
                                .foregroundStyle(.primary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Study sessions")
        .searchable(text: $search, prompt: "Search goals, routes or dates")
        .sheet(item: $selected) { run in
            RunSummaryView(record: store.run(id: run.id) ?? run, isNew: false) { selected = nil }
        }
    }
}

struct StudySessionRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let run: RunRecord
    /// Goals are private, so only study history asks for them.
    var showsGoal = false

    var body: some View {
        Group {
            // Columns get too narrow for whole words at the largest text sizes, so stack instead.
            if typeSize.isAccessibilitySize { stacked } else { columns }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Review this study session and export its PNG recap")
    }

    private var columns: some View {
        HStack(spacing: 12) {
            RouteShape(points: run.path)
                .stroke(Theme.orange, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                .frame(width: 40, height: 40).padding(6)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(Fmt.duration(run.duration)) logged").font(.headline)
                goal(lines: 2)
                Text(run.routeLabel).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                status.font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 4) {
                Text(run.startDate.formatted(date: .abbreviated, time: .omitted))
                Text(run.startDate.formatted(date: .omitted, time: .shortened))
                Image(systemName: "chevron.right").accessibilityHidden(true)
            }.font(.caption).foregroundStyle(.secondary)
        }
    }

    /// The person's own words, shown only in their history on this device.
    @ViewBuilder
    private func goal(lines: Int) -> some View {
        if showsGoal, let goal = StudyGoal.normalized(run.studyGoal) {
            Text("\(Image(systemName: "target")) \(goal)").font(.subheadline).lineLimit(lines)
                .accessibilityLabel("Goal: \(goal)")
            if let outcome = run.goalOutcome {
                Text("Result: \(outcome.title)").font(.caption.bold())
            }
        }
    }

    /// One text, so it wraps between words instead of squeezing each part.
    private var status: Text {
        let group = run.isGroup ? Text("\(Image(systemName: "person.3.fill")) ").accessibilityLabel("Group run") : Text(verbatim: "")
        return Text("\(run.completed ? "Completed" : "Ended early") \(group)· \(Fmt.km(run.distanceKm)) virtual km")
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(Fmt.duration(run.duration)) logged").font(.headline)
            goal(lines: 4)
            Group {
                Text(run.routeLabel)
                Text(run.completed ? "Completed" : "Ended early")
                if run.isGroup { Text("Group run") }
                Text("\(Fmt.km(run.distanceKm)) virtual km")
                Text(run.startDate.formatted(date: .abbreviated, time: .omitted))
                Text(run.startDate.formatted(date: .omitted, time: .shortened))
            }.font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
