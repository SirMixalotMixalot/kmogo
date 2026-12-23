import SwiftUI
import UniformTypeIdentifiers

struct RunSummaryView: View {
    @Environment(AppStore.self) private var store
    @Environment(GroupRunStore.self) private var crew
    @Environment(\.dynamicTypeSize) private var typeSize
    let record: RunRecord
    var arrivedCity: City?
    var isNew: Bool
    var onDone: () -> Void

    @State private var style: ShareStyle = .route
    @State var exporter = RecapExportStore()
    @State private var copied = false
    @State private var saving = false
    @State private var saveDocument: RecapPNGDocument?
    @State private var saveFilename = "roam-session.png"
    @State private var saveFailure: String?
    private var currentRecord: RunRecord { store.run(id: record.id) ?? record }
    private var onMap: Bool { exporter.routeMap != nil }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                content
                if let map = exporter.routeMap { SummaryMapAttribution(map: map) }
            }
            .background { if let map = exporter.routeMap { SummaryMapBackground(map: map) } }
            .toolbarBackground(onMap ? .visible : .automatic, for: .navigationBar)
            .toolbarColorScheme(onMap ? .dark : nil, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: onDone).tint(onMap ? .white : Theme.orange) }
            }
            .task(id: currentRecord.path) { await exporter.loadMap(currentRecord.path) }
            .task(id: RecapRenderRequest(record: currentRecord, style: style)) {
                copied = false
                await exporter.load(RecapRenderRequest(record: currentRecord, style: style))
            }
            .task(id: record.id) {
                if isNew { await crew.followResults(for: record.id, store: store) }
                else { await crew.refreshHistory(for: currentRecord, store: store) }
            }
            .onDisappear { exporter.cancel() }
            .fileExporter(isPresented: $saving, document: saveDocument,
                          contentType: .png, defaultFilename: saveFilename) { result in
                if case .failure = result { saveFailure = "Couldn’t save the PNG. Try another location or share it instead." }
                saveDocument = nil
            }
            .alert("Couldn’t save PNG", isPresented: Binding(get: { saveFailure != nil }, set: { if !$0 { saveFailure = nil } })) {
                Button("OK") { saveFailure = nil }
            } message: { Text(saveFailure ?? "") }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(spacing: 20) {
                header
                highlights
                if isNew, let id = record.groupID, let snapshot = crew.snapshot, snapshot.session.id == id {
                    CrewBoard(snapshot: snapshot, userID: crew.userID, now: crew.serverTime(.now))
                }
                if let attendance = currentRecord.crewAttendance {
                    CrewAttendanceView(attendance: attendance, userID: crew.userID)
                } else if record.isGroup {
                    Text("Roam has no saved list of who joined this older session. Your study time and PNG recap are still available.")
                        .font(.caption).foregroundStyle(.secondary).summaryPanel()
                }
                if record.isGroup, let error = crew.historyError {
                    Text(error).font(.caption).foregroundStyle(.secondary).summaryPanel()
                }
                if let goal = currentRecord.studyGoal { reflection(goal: goal) }
                if let city = arrivedCity { arrival(city) }
                preview
                VStack(spacing: 20) {
                    Picker("Style", selection: $style) {
                        ForEach(ShareStyle.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    VStack(spacing: 8) {
                        shareButtons
                        Text(style == .sticker
                             ? "Transparent PNG image. The preview background isn't exported."
                             : "PNG image with background. Choose Sticker for transparency.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .summaryPanel()
                details
            }
            .padding()
        }
    }

    private var header: some View {
        VStack(spacing: 6) {
            Text(record.completed ? "🏁" : "🏃").font(.system(size: 52)).accessibilityHidden(true)
            Text("You studied \(Fmt.duration(record.duration))")
                .font(.largeTitle.bold())
            Text("\(record.completed ? "Run complete" : "Ended early") · \(Fmt.km(record.distanceKm)) virtual km")
                .font(.headline).foregroundStyle(onMap ? .primary : .secondary)
            Text(record.startDate.formatted(date: .abbreviated, time: .shortened))
                .font(.subheadline).foregroundStyle(onMap ? .primary : .secondary)
        }
        .multilineTextAlignment(.center)
        .padding(.top, 8)
        // The map is always dark, so text placed straight on it is white in light mode too.
        .foregroundStyle(onMap ? .white : .primary)
    }

    /// What the session earned and what comes next, before anything about sharing.
    private var highlights: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("+\(record.coins) \(record.coins == 1 ? "coin" : "coins")", systemImage: "circle.hexagongrid.fill")
                .font(.headline)
            if isNew, let leg = store.state.currentLeg,
               let forecast = JourneyForecast.line(remainingKm: leg.remainingKm, to: leg.to.name, pace: store.pace, runs: store.state.runs) {
                Label(forecast, systemImage: "flag.checkered")
            }
            if record.endedByStrictMode == true {
                Label("Strict mode ended this run because you were away from Roam for over a minute. Your study time up to then is saved.",
                      systemImage: "lock.fill")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .summaryPanel()
    }

    private func reflection(goal: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Your study goal", systemImage: "target").font(.headline)
            Text(goal).frame(maxWidth: .infinity, alignment: .leading)
            Text("How did it go?").font(.subheadline.bold())
            ViewThatFits(in: .horizontal) {
                HStack { outcomeButtons }
                VStack(alignment: .leading) { outcomeButtons }
            }
            Text("You can skip this or change your answer later. Goals and reflections stay off your shared card.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .summaryPanel()
    }

    private var outcomeButtons: some View {
        ForEach(StudyGoalOutcome.allCases) { outcome in
            Button {
                store.recordGoalOutcome(outcome, for: record.id)
            } label: {
                Label(outcome.title, systemImage: currentRecord.goalOutcome == outcome ? "checkmark.circle.fill" : "circle")
                    .fixedSize()
            }
            .buttonStyle(.bordered)
            .tint(currentRecord.goalOutcome == outcome ? Theme.orange : .primary)
            .accessibilityValue(currentRecord.goalOutcome == outcome ? "Selected" : "Not selected")
        }
    }

    private func arrival(_ city: City) -> some View {
        HStack(spacing: 14) {
            Text(city.emoji).font(.system(size: 40))
            VStack(alignment: .leading) {
                Text("You made it to \(city.name)!").font(.headline)
                Text("New city added to your passport.").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding()
        .background(Theme.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 16))
        .background(.background, in: RoundedRectangle(cornerRadius: 16))
    }

    private var preview: some View {
        ZStack {
            if style == .sticker {
                // Show the transparent sticker over a photo-ish backdrop.
                LinearGradient(colors: [.teal, .indigo, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            if let result = exporter.result {
                Image(uiImage: result.image).resizable().scaledToFit()
                    .accessibilityLabel("\(style.rawValue) recap card. \(Fmt.spoken(record.duration)) studied, \(Fmt.km(record.distanceKm)) virtual kilometres, \(record.routeLabel).")
            } else if let error = exporter.errorMessage {
                VStack(spacing: 12) {
                    Image(systemName: "photo.badge.exclamationmark").font(.largeTitle)
                    Text(error).multilineTextAlignment(.center)
                    Button("Try again") {
                        Task { await exporter.load(RecapRenderRequest(record: currentRecord, style: style)) }
                    }.buttonStyle(.bordered)
                }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 460 * 9 / 16, height: 460)
        .background(.background.secondary)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
    }

    private var shareButtons: some View {
        VStack(spacing: 12) {
            if let result = exporter.result {
                ShareLink(item: ShareablePNG(data: result.data),
                          preview: SharePreview("My Roam study run (PNG)", image: Image(uiImage: result.image))) {
                    Label("Share PNG", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.primaryAction)
                .accessibilityHint("Shares your study-run recap as a PNG image.")
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    Button {
                        UIPasteboard.general.setData(result.data, forPasteboardType: UTType.png.identifier)
                        copied = true
                    } label: {
                        Label(copied ? "Copied PNG!" : "Copy PNG", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityHint("Copies the PNG image to the clipboard.")
                    Button {
                        saveDocument = RecapPNGDocument(data: result.data)
                        saveFilename = result.filename
                        saving = true
                    } label: {
                        Label("Save to Files", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .controlSize(.large)
    }

    private var details: some View {
        VStack(spacing: 12) {
            row("Route", record.routeLabel, "map")
            if let place = record.endPlace { row("Finished near", place, "mappin") }
            if let pomodoro = record.pomodoro {
                row("Pomodoro \(pomodoro.label)", "\(record.breaksTaken ?? 0) \(record.breaksTaken == 1 ? "break" : "breaks")", "timer")
            }
            row("Left the app", record.distractions == 0 ? "Never 💪" : "\(record.distractions)×", "eye.slash")
            if record.isGroup { row("Group run", "Shared timer · your journey", "person.3") }
        }
        .summaryPanel()
    }

    private func row(_ title: String, _ value: String, _ icon: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Label(title, systemImage: icon).foregroundStyle(.secondary)
                Spacer()
                Text(value).bold()
            }
            .lineLimit(1)
            VStack(alignment: .leading, spacing: 2) {
                Label(title, systemImage: icon).foregroundStyle(.secondary)
                Text(value).bold()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

}

private extension View {
    /// Opaque, so text and controls stay readable over the map in light and dark mode.
    func summaryPanel() -> some View {
        padding().frame(maxWidth: .infinity)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
    }
}

/// The finished route behind the summary, softened and darkened so the header stays readable.
private struct SummaryMapBackground: View {
    let map: UIImage

    var body: some View {
        GeometryReader { proxy in
            Image(uiImage: map).resizable().scaledToFill()
                // Push the map's own bottom edge off screen; SummaryMapAttribution shows it sharp instead.
                .scaleEffect(1.06, anchor: .top)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                .blur(radius: 2, opaque: true)
                .overlay(.black.opacity(0.55))
                .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The sharp bottom edge of the snapshot, where Apple puts its map attribution. It sits below the
/// scrolling content, so nothing can cover it while the map is on screen.
private struct SummaryMapAttribution: View {
    let map: UIImage

    var body: some View {
        Color.clear
            .aspectRatio(ShareCardView.size.width / ShareCardView.attributionHeight, contentMode: .fit)
            .accessibilityElement()
            .accessibilityLabel("Map from Apple Maps")
            .overlay(alignment: .bottom) { Image(uiImage: map).resizable().scaledToFill().accessibilityHidden(true) }
            .overlay(.black.opacity(0.3))
            .clipped()
            // Clipping hides the rest of the map, but it would still catch touches meant for the summary.
            .allowsHitTesting(false)
    }
}
