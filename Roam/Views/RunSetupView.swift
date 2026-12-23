import SwiftUI
import MapKit

/// Choose a destination once. Every new study run continues forward along it.
struct RunSetupView: View {
    @Environment(AppStore.self) private var store
    @Environment(AccountStore.self) private var account
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(PomodoroPreferences.enabledKey) private var pomodoroOn = false
    @AppStorage(PomodoroPreferences.workKey) private var pomodoroWork = 25
    @AppStorage(PomodoroPreferences.breakKey) private var pomodoroBreak = 5
    @AppStorage(RunLengthPreferences.presetKey) private var preset: RunPreset = .fiveK
    @AppStorage(RunLengthPreferences.minutesKey) private var customMinutes: Double = 60
    @State private var camera: MapCameraPosition = .automatic
    @State private var bigMap = false
    @State private var showFriends = true
    @State private var showDestinations = false
    @State private var showGroup = false
    @State private var pendingInvite: GroupInvite?
    @AppStorage(BlockingPreferences.setupOfferedKey) private var blockingOffered = false
    @State private var offerBlocking = false
    @State private var setUpBlocking = false

    private var requestedKm: Double { preset.km(pace: store.pace, customMinutes: customMinutes) }
    private var leg: Leg? { store.state.currentLeg }
    private var km: Double { min(requestedKm, leg?.remainingKm ?? requestedKm) }
    private var here: Coordinate { store.currentCoordinate }
    private var preview: [Coordinate] { store.journeyRoute(km: km)?.route ?? [] }
    private var visibleFriends: [RoamFriend] { account.friends.filter { $0.coordinate != nil } }
    private var canStart: Bool { leg != nil && leg?.mode != .greatCircle && preview.count >= 2 && km > 0 && !store.isRouting }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // No spacing here: with nothing studied this week, the line would leave a gap.
                    VStack(alignment: .leading, spacing: 0) {
                        TimelineView(.everyMinute) { _ in
                            StudyTimeLine(runs: store.state.runs, now: store.clock())
                        }
                        mapCard
                    }
                    destinationCard
                    if let leg, leg.mode != .greatCircle {
                        Text("Keep moving toward \(leg.to.name). Your next run starts exactly where you left off.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        distancePicker
                        if km < requestedKm {
                            Label("This session finishes the remaining \(Fmt.km(km, digits: 1)) km to \(leg.to.name). Choose a new city afterward to keep going.", systemImage: "flag.checkered")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        PomodoroOptions(duration: store.durationFor(km: km))
                        AppBlockingView(setupRequested: $setUpBlocking)
                        groupButton
                    }
                }
                .padding()
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let leg, leg.mode != .greatCircle { startBar }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Your next study run")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { CoinBadge(coins: store.state.coins) } }
            .onChange(of: preview, initial: true) { _, _ in fitCamera() }
            .sheet(isPresented: $showDestinations) { DestinationPicker() }
            .sheet(isPresented: $showGroup, onDismiss: {
                if let invite = pendingInvite {
                    pendingInvite = nil
                    store.lobbyInvite = invite
                }
            }) { GroupRunCreateView(defaultKm: requestedKm) { pendingInvite = $0 } }
            .alert("Route unavailable", isPresented: Binding(
                get: { store.routeError != nil && !showDestinations },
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

    private func fitCamera() {
        let rect = (preview.count >= 2 ? preview : [here]).boundingMapRect(padding: 0.3, minSize: 1_500)
        if reduceMotion { camera = .rect(rect) }
        else { withAnimation(.easeInOut(duration: 0.4)) { camera = .rect(rect) } }
    }

    private var mapCard: some View {
        Map(position: $camera) {
            if let leg, leg.mode != .greatCircle {
                MapPolyline(coordinates: leg.path.clCoordinates)
                    .stroke(.gray.opacity(0.6), style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [2, 6]))
                Marker(leg.to.name, systemImage: "flag.checkered", coordinate: leg.to.coordinate.cl).tint(.gray)
                MapPolyline(coordinates: preview.clCoordinates)
                    .stroke(.white, style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
                MapPolyline(coordinates: preview.clCoordinates)
                    .stroke(Theme.orange, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
            if showFriends {
                ForEach(visibleFriends) { friend in
                    if let coordinate = friend.coordinate {
                        Marker("\(friend.publicName) · virtual", systemImage: "person.fill", coordinate: coordinate.cl).tint(.blue)
                    }
                }
            }
            Annotation("You · virtual", coordinate: here.cl) { RunnerDot(size: 28) }
        }
        .mapStyle(.standard(elevation: .realistic))
        .mapControls { MapCompass(); MapScaleView() }
        .frame(height: bigMap ? 500 : 280)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 8) {
                Button { bigMap.toggle() } label: {
                    Image(systemName: bigMap ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .frame(width: 44, height: 44).background(.regularMaterial, in: Circle())
                }.accessibilityLabel(bigMap ? "Shrink route map" : "Expand route map")
                Button { fitCamera() } label: {
                    Image(systemName: "scope").frame(width: 44, height: 44).background(.regularMaterial, in: Circle())
                }.accessibilityLabel("Show my planned route")
            }.padding(8).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .overlay(alignment: .topLeading) {
            if !visibleFriends.isEmpty {
                Button { showFriends.toggle() } label: {
                    Image(systemName: showFriends ? "person.2.fill" : "person.2")
                        .frame(width: 44, height: 44).background(.regularMaterial, in: Circle())
                }.accessibilityLabel(showFriends ? "Hide friends" : "Show friends").padding(8)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
        }
    }

    private var destinationCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let leg, leg.mode != .greatCircle {
                let title = VStack(alignment: .leading, spacing: 4) {
                    Text("HEADING TO").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text("\(leg.to.emoji) \(leg.to.name)").font(.title2.bold())
                }
                let change = Button { showDestinations = true } label: {
                    Text("Change city").lineLimit(1).minimumScaleFactor(0.6)
                }.buttonStyle(.bordered)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top) { title; Spacer(); change }
                    VStack(alignment: .leading, spacing: 12) { title; change }
                }
                LegProgressBar(fraction: leg.fraction)
                Text(store.toGo(leg))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text(leg == nil ? "Where will studying take you?" : "Let’s find a road for your journey")
                    .font(.title2.bold())
                Text(leg == nil ? "Choose your next city, then turn study minutes into forward progress. You can add a private goal after starting." : "This older route has no road directions. Pick its destination again or choose another city; your history stays safe.")
                    .foregroundStyle(.secondary)
                Button { showDestinations = true } label: {
                    Label("Choose a destination", systemImage: "flag.checkered")
                }.buttonStyle(.primaryAction)
            }
        }.padding(16).background(.background.secondary, in: RoundedRectangle(cornerRadius: 18))
    }

    private var distancePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Virtual distance").font(.headline)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(RunPreset.allCases) { chip($0).id($0) }
                    }
                }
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
                    Text(customMinutes >= 240 ? "Ultramarathon mode. Legendary. 🔥" : "Slide up to 10 hours for an ultra.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(12)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
            }
        }
    }

    private func chip(_ p: RunPreset) -> some View {
        let detail = p.detail(pace: store.pace, customMinutes: customMinutes, remainingKm: p == preset ? leg?.remainingKm : nil)
        return Button { preset = p } label: {
            DistanceChip(title: p.title, subtitle: detail, selected: p == preset)
        }.buttonStyle(.plain)
            .accessibilityLabel("\(p.title), \(detail)")
            .accessibilityValue(p == preset ? "Selected" : "")
    }

    private func start() {
        let blocker = AppBlocker.shared
        switch BlockingPreferences.startTap(enabled: blocker.enabled, isSetUp: blocker.isSetUp || blocker.willAskForAccess,
                                            alreadyOffered: blockingOffered, offering: offerBlocking) {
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
    private var startBar: some View {
        Button { start() } label: {
            VStack(spacing: 4) {
                Text("Start study run")
                Text("\(Fmt.duration(store.durationFor(km: km))) of study · \(Fmt.km(km, digits: 1)) virtual km")
                    .font(.footnote.weight(.semibold))
            }
        }.buttonStyle(.primaryAction).disabled(!canStart)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .padding(.horizontal).padding(.vertical, 8)
            .background(.bar)
    }

    private var groupButton: some View {
        Button { showGroup = true } label: {
            Label("Study with a group", systemImage: "person.3.fill").frame(maxWidth: .infinity, minHeight: 44)
        }.buttonStyle(.bordered).controlSize(.large).disabled(!canStart)
    }
}

/// The last length chosen on this device, so a usual session is one tap away.
enum RunLengthPreferences {
    static let presetKey = "roam.setup.length"
    static let minutesKey = "roam.setup.customMinutes"
}

struct DistanceChip: View {
    let title: String
    let subtitle: String
    let selected: Bool

    var body: some View {
        VStack(spacing: 2) {
            Text(title).font(.headline.weight(.heavy))
            Text(subtitle).font(.caption2).opacity(0.8)
        }
        .frame(minWidth: 64)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .foregroundStyle(selected ? .white : .primary)
        .background(selected ? AnyShapeStyle(Theme.orange) : AnyShapeStyle(.background.secondary),
                    in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
    }
}
