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

    @ScaledMetric(relativeTo: .headline) private var iconWidth: CGFloat = 24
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
            .background {
                if let map = exporter.routeMap { SummaryMapBackground(map: map) } else { Theme.page.ignoresSafeArea() }
            }
            .toolbarBackground(onMap ? .visible : .automatic, for: .navigationBar)
            .toolbarColorScheme(onMap ? .dark : nil, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: onDone).tint(onMap ? .white : Theme.accent) }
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
                if case .failure = result { saveFailure = "Try another location, or share the picture instead." }
                saveDocument = nil
            }
            .alert("Couldn’t save the picture", isPresented: Binding(get: { saveFailure != nil }, set: { if !$0 { saveFailure = nil } })) {
                Button("OK") { saveFailure = nil }
            } message: { Text(saveFailure ?? "") }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(spacing: 16) {
                header
                highlights
                if let city = arrivedCity { ArrivalCard(city: city) }
                if let goal = currentRecord.studyGoal { reflection(goal: goal) }
                if isNew, let id = record.groupID, let snapshot = crew.snapshot, snapshot.session.id == id {
                    CrewBoard(snapshot: snapshot, userID: crew.userID, now: crew.serverTime(.now))
                }
                if let attendance = currentRecord.crewAttendance {
                    CrewAttendanceView(attendance: attendance, userID: crew.userID)
                } else if record.isGroup {
                    Text("Roam has no saved list of who joined this older session.")
                        .font(.caption).foregroundStyle(.secondary).card()
                }
                if record.isGroup, let error = crew.historyError {
                    Text(error).font(.caption).foregroundStyle(.secondary).card()
                }
                TimeLapseSummary(record: record)
                preview
                sharing
                details
            }
            .padding()
        }
    }

    private var sharing: some View {
        VStack(spacing: 14) {
            Picker("Style", selection: $style) {
                ForEach(ShareStyle.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            shareButtons
            if style == .sticker {
                Text("The sticker has a clear background, so you can put it on your own photo.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .card()
    }

    private var header: some View {
        VStack(spacing: 6) {
            Text(record.completed ? "🏁" : "🏃").font(.system(size: 52)).accessibilityHidden(true)
            Text("You studied \(Fmt.duration(record.duration))")
                .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                .accessibilityAddTraits(.isHeader)
            Text("\(record.completed ? "Session complete" : "Ended early") · \(record.startDate.formatted(date: .abbreviated, time: .shortened))")
                .font(.subheadline).foregroundStyle(onMap ? .primary : .secondary)
        }
        .multilineTextAlignment(.center)
        .padding(.vertical, 8)
        // The map is always dark, so text placed straight on it is white in light mode too.
        .foregroundStyle(onMap ? .white : .primary)
    }

    /// What the session added up to: today, the trip and the coins, before anything about sharing.
    private var highlights: some View {
        let text = SummaryHighlights(record: record, isNew: isNew, arrivedCity: arrivedCity, visit: store.arrivalVisit, state: store.state, pace: store.pace, now: store.clock())
        return VStack(alignment: .leading, spacing: 14) {
            if let today = text.today { highlight("clock.fill", Theme.accent, today) }
            highlight("flag.checkered", Theme.accent, text.distance, text.forecast)
            highlight("circle.hexagongrid.fill", Theme.coin, text.coins, text.coinsNote)
            if record.endedByStrictMode == true {
                highlight("lock.fill", .secondary, "Strict mode ended this session",
                          "You were away from Roam for over a minute. Your study time up to then is saved.")
            }
        }
        .card()
    }

    private func highlight(_ symbol: String, _ color: Color, _ title: String, _ note: String? = nil) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(.headline, design: .rounded, weight: .bold)).monospacedDigit()
                if let note { Text(note).font(.subheadline).foregroundStyle(.secondary) }
            }
        } icon: { Image(systemName: symbol).foregroundStyle(color).frame(width: iconWidth) }
            .accessibilityElement(children: .combine)
    }

    private func reflection(goal: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Your study goal", systemImage: "target").sectionTitle()
            Text(goal).frame(maxWidth: .infinity, alignment: .leading)
            Text("How did it go?").font(.subheadline.bold())
            ViewThatFits(in: .horizontal) {
                HStack { outcomeButtons }
                VStack(alignment: .leading) { outcomeButtons }
            }
            Text("Only you see this. You can change your answer later.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .card()
    }

    private var outcomeButtons: some View {
        ForEach(StudyGoalOutcome.allCases) { outcome in
            let selected = currentRecord.goalOutcome == outcome
            Button { store.recordGoalOutcome(outcome, for: record.id) } label: {
                ChoiceChip(title: outcome.title, selected: selected)
                    // The chip is the card's own colour until it's chosen.
                    .overlay { if !selected { RoundedRectangle.inset.strokeBorder(.tertiary) } }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }

    private var preview: some View {
        ZStack {
            if style == .sticker {
                // Show the transparent sticker over a photo-ish backdrop.
                LinearGradient(colors: [Theme.night, Theme.dusk, Theme.action], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            if let result = exporter.result {
                Image(uiImage: result.image).resizable().scaledToFit()
                    .accessibilityLabel("\(style.rawValue) recap card. \(Fmt.spoken(record.duration)) studied, \(Fmt.km(record.distanceKm)) kilometres, \(record.routeLabel).")
            } else if let error = exporter.errorMessage {
                VStack(spacing: 12) {
                    Image(systemName: "photo.badge.exclamationmark").font(.largeTitle)
                    Text(error).multilineTextAlignment(.center)
                    Button("Try again") {
                        Task { await exporter.load(RecapRenderRequest(record: currentRecord, style: style)) }
                    }.buttonStyle(.smallAction)
                }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 460 * 9 / 16, height: 460)
        .background(Theme.card)
        .clipShape(.surface)
        .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
    }

    private var shareButtons: some View {
        VStack(spacing: 8) {
            if let result = exporter.result {
                ShareLink(item: ShareablePNG(data: result.data),
                          preview: SharePreview("My Roam study session", image: Image(uiImage: result.image))) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.primaryAction)
                .accessibilityHint("Shares this picture of your session.")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { quietActions(result) }
                    VStack(spacing: 4) { quietActions(result) }
                }
                .buttonStyle(.smallAction)
            }
        }
    }

    @ViewBuilder private func quietActions(_ result: RenderedRecap) -> some View {
        Button {
            UIPasteboard.general.setData(result.data, forPasteboardType: UTType.png.identifier)
            copied = true
        } label: {
            Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
        }
        .accessibilityHint("Copies the picture.")
        Button {
            saveDocument = RecapPNGDocument(data: result.data)
            saveFilename = result.filename
            saving = true
        } label: {
            Label("Save", systemImage: "square.and.arrow.down")
        }
        .accessibilityHint("Saves the picture to Files.")
    }

    private var details: some View {
        VStack(spacing: 12) {
            row("Route", record.routeLabel, "map")
            if let place = record.endPlace { row("Finished near", place, "mappin") }
            if let pomodoro = record.pomodoro {
                row("Pomodoro \(pomodoro.label)", "\(record.breaksTaken ?? 0) \(record.breaksTaken == 1 ? "break" : "breaks")", "timer")
            }
            row("Left the app", record.distractions == 0 ? "Never 💪" : "\(record.distractions)×", "eye.slash")
            if record.isGroup { row("Group session", "Shared timer", "person.3") }
        }
        .card()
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

/// The words in the summary's first card.
struct SummaryHighlights {
    /// All of today's study, or nil when it would only confuse: on an older session, or when nothing real counts yet.
    var today: String?
    var distance: String
    var forecast: String?
    var coins: String
    var coinsNote: String?

    init(record: RunRecord, isNew: Bool, arrivedCity: City?, visit: CityVisit, state: GameState, pace: Int, now: Date) {
        let studied = StudyTotals.current(state.runs, period: .day, now: now)
        if studied >= 1, isNew || Calendar.current.isDate(record.endDate, inSameDayAs: now) {
            today = "Today: \(StudyTotals.text(studied))"
        }
        let km = "\(Fmt.km(record.distanceKm)) km"
        distance = record.explore ? "\(km) along your route"
            : arrivedCity?.name == record.legTo && visit != .edge ? "\(km), all the way to \(record.legTo)" : "\(km) closer to \(record.legTo)"
        if isNew, let leg = state.currentLeg {
            forecast = JourneyForecast.line(remainingKm: leg.remainingKm, to: leg.to.name, pace: pace, runs: state.runs)
        }
        coins = record.coins == 0 ? "No coins this time" : "+\(record.coins.formatted()) \(record.coins == 1 ? "coin" : "coins") to spend on tickets"
        coinsNote = record.completed || record.coins == 0 ? nil : "Sessions that end early earn half the coins."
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
