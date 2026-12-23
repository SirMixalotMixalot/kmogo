import SwiftUI
import MapKit

/// Home. How much you've studied, where you're heading, how long to study next, and one button to begin.
struct StudyView: View {
    @Environment(AppStore.self) private var store
    @AppStorage(PomodoroPreferences.enabledKey) private var pomodoroOn = false
    @AppStorage(PomodoroPreferences.workKey) private var pomodoroWork = 25
    @AppStorage(PomodoroPreferences.breakKey) private var pomodoroBreak = 5
    @AppStorage(RunLengthPreferences.presetKey) private var preset: RunPreset = .fortyFive
    @AppStorage(RunLengthPreferences.minutesKey) private var customMinutes: Double = 60
    @State private var camera: MapCameraPosition = .automatic
    @State private var showDestinations = false
    @State private var showGroup = false
    @State private var showShop = StudyView.opensShop
    @State private var isOnScreen = false
    @State private var pendingInvite: GroupInvite?
    @AppStorage(BlockingPreferences.setupOfferedKey) private var blockingOffered = false
    @State private var offerBlocking = false
    @State private var setUpBlocking = false

    /// DEBUG: `-shop` opens the shop (handy for screenshots).
    private static var opensShop: Bool { ProcessInfo.processInfo.arguments.contains("-shop") }

    private var requestedKm: Double { preset.km(pace: store.pace, customMinutes: customMinutes) }
    private var leg: Leg? { store.state.currentLeg.flatMap { $0.mode == .greatCircle ? nil : $0 } }
    private var km: Double { min(requestedKm, leg?.remainingKm ?? requestedKm) }
    private var here: Coordinate { store.currentCoordinate }
    private var preview: [Coordinate] { store.journeyRoute(km: km)?.route ?? [] }
    private var canStart: Bool { leg != nil && preview.count >= 2 && km > 0 && !store.isRouting }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    NavigationLink { StudySessionsView() } label: {
                        TimelineView(.everyMinute) { _ in
                            StudyTimeTiles(runs: store.state.runs, now: store.clock())
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens your study history")
                    destinationCard
                    if leg != nil {
                        lengthPicker
                        options
                        Button { showGroup = true } label: { Label("Study with a group", systemImage: "person.3.fill") }
                            .buttonStyle(.secondaryAction).disabled(!canStart)
                    }
                }
                .padding(.horizontal).padding(.bottom, 24)
            }
            .roamPage()
            .bottomAction { startButton }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Study")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showShop = true } label: { CoinBadge(coins: store.state.coins) }
                        .accessibilityHint("Opens tickets")
                }
            }
            .onAppear {
                isOnScreen = true
                keepSavedLength()
            }
            .onDisappear { isOnScreen = false }
            .onChange(of: preview, initial: true) { _, _ in
                camera = .rect((preview.count >= 2 ? preview : [here]).boundingMapRect(padding: 0.3, minSize: 1_500))
            }
            .sheet(isPresented: $showDestinations) { DestinationPicker() }
            .sheet(isPresented: $showShop) { ShopView() }
            .sheet(isPresented: $showGroup, onDismiss: {
                if let invite = pendingInvite {
                    pendingInvite = nil
                    store.lobbyInvite = invite
                }
            }) { GroupRunCreateView(defaultKm: requestedKm) { pendingInvite = $0 } }
            .alert("Route unavailable", isPresented: Binding(
                // The city picker shows its own, wherever it was opened from.
                get: { store.routeError != nil && isOnScreen && !showDestinations && !showShop },
                set: { if !$0 { store.routeError = nil } })) {
                    Button("OK", role: .cancel) { store.routeError = nil }
                } message: { Text(store.routeError ?? "") }
            .alert("App blocking is off", isPresented: $offerBlocking) {
                Button("Start without blocking") { startNow() }
                Button("Set up") { setUpBlocking = true }
            } message: {
                Text("Choose apps to block while you study, or start now. You can set it up later here or in Settings.")
            }
        }
    }

    // MARK: - Where

    private var destinationCard: some View {
        VStack(spacing: 0) {
            map
            VStack(alignment: .leading, spacing: 10) {
                if let leg {
                    let title = Text("\(leg.to.emoji) \(leg.to.name)").cardTitle()
                        .accessibilityLabel("Heading to \(leg.to.name)")
                    let change = Button("Change city") { showDestinations = true }.buttonStyle(.smallAction)
                    ViewThatFits(in: .horizontal) {
                        HStack { title; Spacer(); change }
                        VStack(alignment: .leading, spacing: 8) { title; change }
                    }
                    LegProgressBar(fraction: leg.fraction)
                    Text(store.toGo(leg)).font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text(store.state.currentLeg == nil ? "Where will studying take you?" : "Let’s find a road for your journey").cardTitle()
                    Text(store.state.currentLeg == nil
                         ? "Pick a city. Every minute you study moves you closer to it."
                         : "This older route has no road directions. Pick its destination again or choose another city; your history stays safe.")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.card).clipShape(.surface)
    }

    /// A picture of the next stretch. The Journey tab has the map to explore.
    private var map: some View {
        Map(position: $camera, interactionModes: []) {
            if let leg {
                MapPolyline(coordinates: leg.path.clCoordinates)
                    .stroke(Theme.ahead.opacity(0.7), style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [2, 6]))
                Marker(leg.to.name, systemImage: "flag.checkered", coordinate: leg.to.coordinate.cl).tint(Theme.aheadPin)
                MapPolyline(coordinates: preview.clCoordinates)
                    .stroke(.white, style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
                MapPolyline(coordinates: preview.clCoordinates)
                    .stroke(Theme.orange, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
            Annotation("You", coordinate: here.cl) { RunnerDot(size: 28) }.annotationTitles(.hidden)
        }
        .mapStyle(.standard(elevation: .realistic))
        .keepsMapUntilSettled()
        .frame(height: 110)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(leg.map { "Map of your next stretch toward \($0.to.name)" } ?? "Map of where you are")
    }

    // MARK: - How long

    private var lengthPicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("How long?").sectionTitle()
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(RunPreset.studyChoices) { chip($0).id($0) }
                    }
                }
                .scrollClipDisabled()
                // A remembered choice may be off to the side.
                .onAppear { proxy.scrollTo(preset, anchor: .center) }
            }
            if preset == .custom {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Study for \(Fmt.duration(store.durationFor(km: km)))").font(.subheadline.bold())
                        Spacer()
                        Text("\(Fmt.km(km, digits: 1)) km").monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: $customMinutes, in: 10...600, step: 5)
                        .accessibilityLabel("Study time").accessibilityValue(Fmt.spoken(customMinutes * 60))
                }
                .card()
            }
            if let leg, km < requestedKm {
                Label("You’ll reach \(leg.to.name) after \(Fmt.duration(store.durationFor(km: km))). Then you can pick a new city.",
                      systemImage: "flag.checkered")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func chip(_ p: RunPreset) -> some View {
        let detail = p.detail(pace: store.pace, customMinutes: customMinutes, remainingKm: p == preset ? leg?.remainingKm : nil)
        return Button { preset = p } label: {
            ChoiceChip(title: p.title, subtitle: detail, selected: p == preset)
        }.buttonStyle(.plain)
            .accessibilityLabel("\(p.title), \(detail)")
            .accessibilityAddTraits(p == preset ? .isSelected : [])
    }

    /// Someone who last chose a 10K keeps the same study time, now shown in minutes.
    private func keepSavedLength() {
        let kept = RunLengthPreferences.inMinutes(preset, customMinutes: customMinutes, pace: store.pace)
        if kept.preset != preset { preset = kept.preset }
        if kept.minutes != customMinutes { customMinutes = kept.minutes }
    }

    // MARK: - Options

    private var options: some View {
        VStack(alignment: .leading, spacing: 16) {
            PomodoroOptions(duration: store.durationFor(km: km))
            Divider()
            AppBlockingView(setupRequested: $setUpBlocking)
        }
        .card()
    }

    // MARK: - Start

    private func start() {
        let blocker = AppBlocker.shared
        switch BlockingPreferences.startTap(enabled: blocker.enabled, isSetUp: blocker.isSetUp || blocker.willAskForAccess,
                                            // The very first session starts with nothing in the way.
                                            alreadyOffered: blockingOffered || store.state.runs.isEmpty, offering: offerBlocking) {
        case .offerSetup:
            blockingOffered = true
            offerBlocking = true
        case .start: startNow()
        case .ignore: break
        }
    }

    private func startNow() {
        store.startRun(km: km, pomodoro: pomodoroOn ? Pomodoro(workMinutes: pomodoroWork, breakMinutes: pomodoroBreak) : nil)
    }

    /// Always on screen above the tab bar, so starting never needs a scroll.
    @ViewBuilder private var startButton: some View {
        if leg == nil {
            Button { showDestinations = true } label: {
                if store.isRouting { Label("Finding your route…", systemImage: "map") } else { Text("Choose a city to start") }
            }.buttonStyle(.primaryAction).disabled(store.isRouting)
        } else {
            Button { start() } label: {
                VStack(spacing: 2) {
                    Text("Start studying")
                    Text("\(Fmt.duration(store.durationFor(km: km))) · \(Fmt.km(km, digits: 1)) km closer")
                        .font(.footnote.weight(.semibold))
                }
            }.buttonStyle(.primaryAction).disabled(!canStart)
        }
    }
}

extension View {
    /// Keeps a screen's main button in reach above the tab bar.
    @ViewBuilder func bottomAction(@ViewBuilder _ content: () -> some View) -> some View {
        let bar = content().dynamicTypeSize(...DynamicTypeSize.accessibility2).padding(.horizontal).padding(.vertical, 8)
        if #available(iOS 26, *) {
            safeAreaBar(edge: .bottom, spacing: 0) { bar }
        } else {
            safeAreaInset(edge: .bottom, spacing: 0) { bar.background(.bar) }
        }
    }
}

/// The last length chosen on this device, so a usual session is one tap away.
enum RunLengthPreferences {
    static let presetKey = "roam.setup.length"
    static let minutesKey = "roam.setup.customMinutes"

    /// Older versions saved running distances. This finds the same study time among today's choices.
    static func inMinutes(_ preset: RunPreset, customMinutes: Double, pace: Int) -> (preset: RunPreset, minutes: Double) {
        guard !RunPreset.studyChoices.contains(preset), let km = preset.km else { return (preset, customMinutes) }
        let minutes = min(600, max(10, (km * Double(pace) / 60 / 5).rounded() * 5))
        if let same = RunPreset.studyChoices.first(where: { $0.minutes == minutes }) { return (same, customMinutes) }
        return (.custom, minutes)
    }
}
