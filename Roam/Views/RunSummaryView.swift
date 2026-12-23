import SwiftUI
import UniformTypeIdentifiers

struct RunSummaryView: View {
    @Environment(AppStore.self) private var store
    @Environment(GroupRunStore.self) private var crew
    let record: RunRecord
    var arrivedCity: City?
    var isNew: Bool
    var onDone: () -> Void

    @State private var style: ShareStyle = .route
    @State private var exporter = RecapExportStore()
    @State private var copied = false
    @State private var saving = false
    @State private var saveDocument: RecapPNGDocument?
    @State private var saveFilename = "roam-session.png"
    @State private var saveFailure: String?
    private var currentRecord: RunRecord { store.run(id: record.id) ?? record }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    header
                    if isNew, let id = record.groupID, let snapshot = crew.snapshot, snapshot.session.id == id {
                        CrewBoard(snapshot: snapshot, userID: crew.userID, now: crew.serverTime(.now))
                    }
                    if let attendance = currentRecord.crewAttendance {
                        CrewAttendanceView(attendance: attendance, userID: crew.userID)
                    } else if record.isGroup {
                        Text("No saved crew roster for this older session. Your study time and PNG recap are still available.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if record.isGroup, let error = crew.historyError {
                        Text(error).font(.caption).foregroundStyle(.secondary)
                    }
                    if let goal = currentRecord.studyGoal { reflection(goal: goal) }
                    if let city = arrivedCity { arrival(city) }
                    preview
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
                    details
                }
                .padding()
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: onDone) }
            }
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
            .sensoryFeedback(.success, trigger: isNew && record.completed)
        }
    }

    private var header: some View {
        VStack(spacing: 6) {
            Text(record.completed ? "🏁" : "🛑").font(.system(size: 52))
            Text(record.completed ? "Run complete!" : (record.isGroup ? "Your group run ended early" : "Run ended early"))
                .font(.largeTitle.bold())
            Text("\(Fmt.km(record.distanceKm)) virtual km · \(Fmt.duration(record.duration)) logged study time")
                .font(.headline).foregroundStyle(.secondary)
            Text(record.startDate.formatted(date: .abbreviated, time: .shortened))
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.top, 8)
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
        .padding()
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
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
            .tint(currentRecord.goalOutcome == outcome ? Theme.orange : .gray)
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
    }

    private var preview: some View {
        ZStack {
            if style == .sticker {
                // Show the transparent sticker over a photo-ish backdrop.
                LinearGradient(colors: [.teal, .indigo, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            if let result = exporter.result {
                Image(uiImage: result.image).resizable().scaledToFit()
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
        .aspectRatio(9 / 16, contentMode: .fit)
        .frame(maxHeight: 460)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
    }

    private var shareButtons: some View {
        VStack(spacing: 12) {
            if let result = exporter.result {
                HStack(spacing: 12) {
                    ShareLink(item: ShareablePNG(data: result.data),
                              preview: SharePreview("My Roam study run (PNG)", image: Image(uiImage: result.image))) {
                        Label("Share PNG", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityHint("Shares your study-run recap as a PNG image.")
                    Button {
                        UIPasteboard.general.setData(result.data, forPasteboardType: UTType.png.identifier)
                        copied = true
                    } label: {
                        Label(copied ? "Copied PNG!" : "Copy PNG", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityHint("Copies the PNG image to the clipboard.")
                }
                Button {
                    saveDocument = RecapPNGDocument(data: result.data)
                    saveFilename = result.filename
                    saving = true
                } label: {
                    Label("Save PNG to Files", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
                }.buttonStyle(.bordered)
            }
        }
        .controlSize(.large)
    }

    private var details: some View {
        VStack(spacing: 12) {
            row("Coins earned", "+\(record.coins)", "circle.hexagongrid.fill")
            row("Route", record.routeLabel, "map")
            if let place = record.endPlace { row("Finished near", place, "mappin") }
            row("Left the app", record.distractions == 0 ? "Never 💪" : "\(record.distractions)×", "eye.slash")
            if record.isGroup { row("Group run", "Shared timer · your journey", "person.3") }
        }
        .padding()
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
    }

    private func row(_ title: String, _ value: String, _ icon: String) -> some View {
        HStack {
            Label(title, systemImage: icon).foregroundStyle(.secondary)
            Spacer()
            Text(value).bold().multilineTextAlignment(.trailing)
        }
    }

}
