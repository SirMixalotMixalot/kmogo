import SwiftUI
import MapKit

struct ActiveRunView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    let run: ActiveRun
    private let track: Track

    init(run: ActiveRun, confirmEnd: Bool = false) {
        self.run = run
        _confirmEnd = State(initialValue: confirmEnd)
        let track = Track(run.route)
        self.track = track
        // Start already locked onto the runner, so the map never reports a far-out "automatic" zoom.
        let now = Date()
        _camera = State(initialValue: .camera(MapCamera(centerCoordinate: run.coordinate(at: now, track: track).cl,
                                                        distance: 650, heading: run.heading(at: now, track: track),
                                                        pitch: 62)))
    }

    @State private var camera: MapCameraPosition

    /// Marketing staging flags: `-cleanRun` hides all UI (map + runner only),
    /// `-marketing` hides cheat-only UI.
    private let cleanRun = ProcessInfo.processInfo.arguments.contains("-cleanRun")
    private let marketing = ProcessInfo.processInfo.arguments.contains("-marketing")
    @State private var follow = true
    @State private var followDistance: Double = 650
    @State private var satellite = true
    @State private var showStreetView = true
    @State private var bigStreetView = false
    @State private var scene: MKLookAroundScene?
    @State private var lookAroundTask: Task<Void, Never>?
    @State private var sceneChecked = false
    @State private var lastLookup = Date.distantPast
    @State private var lookupKm = -1.0
    @State private var streetName: String?
    @State private var toast: String?
    @State private var lastWholeKm = -1
    @State private var confirmEnd: Bool
    @State private var browsing: BrowsingScene?
    @State private var editingGoal = false

    private var leg: Leg? {
        guard run.kind == .journey, let leg = store.state.currentLeg, leg.id == run.legID else { return nil }
        return leg
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date
            ZStack {
                map(now: now).ignoresSafeArea()
                if follow {
                    RunnerSprite(size: 46, warp: run.warp, paused: run.isPaused)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }
                if !cleanRun { overlays(now: now) }
            }
            .onChange(of: Int(now.timeIntervalSince1970)) { update(now: now) }
        }
        .task {
            lastWholeKm = Int(run.distanceKm(at: .now))
            update(now: .now, animated: false)
            while !Task.isCancelled {
                store.tick()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .sheet(isPresented: $editingGoal) { RunGoalEditor(runID: run.id, goal: run.studyGoal) }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = !run.isPaused }
        .onChange(of: run.isPaused) { _, paused in UIApplication.shared.isIdleTimerDisabled = !paused }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            lookAroundTask?.cancel()
        }
        .alert(run.group == nil ? "End your run early?" : "Leave this group run?", isPresented: $confirmEnd) {
            Button(run.group == nil ? "End run" : "Leave group", role: .destructive) { store.finishRun(completed: false) }
            Button(run.group == nil ? (run.isPaused ? "Keep paused" : "Keep running") : "Stay in group", role: .cancel) {}
        } message: {
            Text(run.group == nil ? "You'll keep the distance you've covered, but only earn half the coins." : "Only you will leave. Your friends’ timers continue. You keep your logged study time and distance, with the early-finish coin reward.")
        }
        .sheet(item: $browsing) { InteractiveStreetView(scene: $0.scene).timeLapseIndicator() }
    }

    private func overlays(now: Date) -> some View {
        VStack(spacing: 10) {
            header
            #if targetEnvironment(simulator)
            if let blocker = store.appBlocker, let end = blocker.demoBlockingUntil, end > now {
                Label("Demo blocking active · \(blocker.demoApps.count) sample \(blocker.demoApps.count == 1 ? "app" : "apps")", systemImage: "hand.raised.fill")
                    .font(.caption.bold()).padding(10)
                    .background(.regularMaterial, in: Capsule())
            }
            #endif
            if showStreetView { streetViewCard }
            Spacer()
            if let toast {
                Text(toast)
                    .font(.headline)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Theme.orange, in: Capsule())
                    .foregroundStyle(.white)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            TimeLapseControl()
            if let invite = run.group, invite.isSocial { CrewButton(invite: invite) }
            panel(now: now).layoutPriority(1)
        }
    }

    // MARK: - Per-second updates

    private func update(now: Date, animated: Bool = true) {
        let here = run.coordinate(at: now, track: track)
        if follow {
            let cam = MapCamera(centerCoordinate: here.cl, distance: followDistance,
                                heading: run.heading(at: now, track: track), pitch: 62)
            if animated && !reduceMotion {
                withAnimation(.linear(duration: 1)) { camera = .camera(cam) }
            } else {
                camera = .camera(cam)
            }
        }

        // Kilometre splits.
        let whole = Int(run.distanceKm(at: now) + 1e-6)
        if whole > lastWholeKm, lastWholeKm >= 0 {
            // The last kilometre is felt as the finish.
            if Double(whole) < run.plannedKm - 1e-6 { HapticCue.kilometre.play() }
            showToast("🎉 KM \(whole) done · \(Fmt.pace(run.paceSecPerKm)) split")
        }
        lastWholeKm = max(lastWholeKm, whole)

        // Street view + street name, every ~200 m (and at most every 8 s of real time).
        let km = run.distanceKm(at: now)
        if km - lookupKm >= 0.2 || lookupKm < 0, now.timeIntervalSince(lastLookup) >= 8 {
            lookupKm = km
            lastLookup = now
            lookAroundTask?.cancel()
            lookAroundTask = Task { await lookAround(at: here) }
        }
    }

    private func lookAround(at c: Coordinate) async {
        if showStreetView {
            let found = try? await MKLookAroundSceneRequest(coordinate: c.cl).scene
            guard !Task.isCancelled, showStreetView else { return }
            // Keep the last good scene when there's no coverage for a moment.
            if let found { scene = found }
            sceneChecked = true
        }
        guard !Task.isCancelled else { return }
        if let name = await PlaceNamer.street(at: c), !Task.isCancelled { streetName = name }
    }

    private func showToast(_ text: String) {
        withAnimation(.spring) { toast = text }
        Task {
            try? await Task.sleep(for: .seconds(3))
            withAnimation(.easeOut) { if toast == text { toast = nil } }
        }
    }

    private func overview() {
        withAnimation(.easeInOut(duration: 0.8)) {
            camera = .rect(run.route.boundingMapRect(padding: 0.3, minSize: 1_200))
        }
    }

    // MARK: - Map

    private func map(now: Date) -> some View {
        let done = run.donePath(at: now, track: track)
        let ahead = run.aheadPath(at: now, track: track)
        let here = run.coordinate(at: now, track: track)
        return Map(position: $camera) {
            if let leg {
                MapPolyline(coordinates: leg.path.clCoordinates)
                    .stroke(.gray.opacity(0.5), style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [2, 7]))
            }
            MapPolyline(coordinates: ahead.clCoordinates)
                .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            MapPolyline(coordinates: done.clCoordinates)
                .stroke(Theme.orange, style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
            if let start = run.route.first {
                Annotation("", coordinate: start.cl) {
                    Circle().fill(.white).frame(width: 12, height: 12).overlay(Circle().stroke(.black, lineWidth: 2))
                }
            }
            if let finish = run.route.last {
                Annotation("Finish", coordinate: finish.cl) {
                    Image(systemName: "flag.checkered").font(.title3).padding(6)
                        .background(.white, in: Circle())
                }
            }
            if !follow {
                Annotation("", coordinate: here.cl) { RunnerSprite(size: 34, warp: run.warp, paused: run.isPaused) }
            }
        }
        .mapStyle(satellite ? .hybrid(elevation: .realistic, pointsOfInterest: .excludingAll)
                            : .standard(elevation: .realistic))
        .mapControls { MapCompass() }
        .onMapCameraChange(frequency: .onEnd) { ctx in
            // Remember the user's pinch-zoom level while following.
            if follow { followDistance = min(max(ctx.camera.distance, 150), 5_000) }
        }
    }

    // MARK: - Overlays

    private var header: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                                                  : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.bold()).lineLimit(1)
                if let streetName {
                    Text("Now on \(streetName)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        .contentTransition(.opacity)
                }
            }
            .minimumScaleFactor(typeSize.isAccessibilitySize ? 0.6 : 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) { mapButtons }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 30))
        .padding(.horizontal)
    }

    @ViewBuilder private var mapButtons: some View {
        headerButton(follow ? "location.north.line.fill" : "location.north.line") {
            follow.toggle()
            if follow { update(now: .now) } else { overview() }
        }
        .accessibilityLabel("Follow runner").accessibilityValue(follow ? "On" : "Off")
        headerButton(satellite ? "globe.americas.fill" : "map") { satellite.toggle() }
            .accessibilityLabel("Satellite map").accessibilityValue(satellite ? "On" : "Off")
        headerButton(showStreetView ? "binoculars.fill" : "binoculars") {
            withAnimation(.easeInOut(duration: 0.2)) { showStreetView.toggle() }
            lookAroundTask?.cancel()
            if showStreetView { lookupKm = -1; lastLookup = .distantPast }
        }
        .accessibilityLabel(showStreetView ? "Hide Street View" : "Show Street View")
    }

    private var title: String {
        if let host = run.group?.host {
            return host == store.publicName ? "Group run" : "Group run with \(host)"
        }
        if let leg { return "\(leg.from.name) → \(leg.to.name)" }
        return "Study run"
    }

    private func headerButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.semibold)).frame(width: 44, height: 44)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
    }

    private var streetViewCard: some View {
        ZStack {
            if let scene {
                StableLookAroundPreview(scene: scene)
                    .transaction { $0.animation = nil }
            } else {
                VStack(spacing: 4) {
                    Image(systemName: sceneChecked ? "tree.fill" : "binoculars").font(.title2)
                    Text(sceneChecked ? "No street view here, just trees and open road." : "Looking around…")
                        .font(.caption).multilineTextAlignment(.center)
                }
                .foregroundStyle(.secondary)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.regularMaterial)
            }
        }
        .frame(height: bigStreetView ? 260 : 130)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        // These controls sit on a fixed-height picture, so they stop growing before they cover it.
        .overlay(alignment: .topLeading) {
            if let scene {
                Button {
                    // Hold this scene stable while browsing. Live route updates stay in the inset.
                    browsing = BrowsingScene(scene: scene)
                } label: {
                    Label("Look around", systemImage: "viewfinder")
                        .font(.caption.bold()).padding(.horizontal, 10).frame(minHeight: 44)
                        .background(.regularMaterial, in: Capsule())
                }.padding(6).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { bigStreetView.toggle() }
                } label: {
                    Image(systemName: bigStreetView ? "chevron.up" : "chevron.down")
                        .font(.caption.bold()).padding(8).background(.thinMaterial, in: Circle())
                }
                .accessibilityLabel(bigStreetView ? "Shrink Street View" : "Expand Street View")
                Button {
                    lookAroundTask?.cancel()
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showStreetView = false
                        bigStreetView = false
                    }
                } label: {
                    Image(systemName: "xmark").font(.caption.bold())
                        .padding(8).background(.thinMaterial, in: Circle())
                }
                .accessibilityLabel("Hide Street View")
            }
            .padding(6)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .padding(.horizontal)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    @ViewBuilder private func breakStatus(now: Date) -> some View {
        let left = run.breakEndsAt.map { $0.timeIntervalSince(now) } ?? 0
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            Text(left > 0 && store.appBlocker?.isOn == true ? "Your selected apps are available." : "No study time is logged until you resume.")
                .font(.caption).foregroundStyle(.secondary)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            if run.canExtendBreak {
                Button("+5 min") { store.extendBreak() }
                    .buttonStyle(.bordered).controlSize(.small)
                    .accessibilityLabel("Add 5 minutes to this break")
            }
        }
    }

    private func status(now: Date, fraction: Double) -> some View {
        VStack(spacing: 12) {
            RunTimer(run: run, now: now, showsWarp: !marketing)
            LegProgressBar(fraction: fraction)
            RunGoalRow(goal: run.studyGoal) { editingGoal = true }
            StatTiles {
                StatTile(label: "Virtual distance", value: Fmt.km(run.distanceKm(at: now)), unit: "/ \(Fmt.km(run.plannedKm, digits: 1)) km")
                StatTile(label: "Pace", value: Fmt.pace(run.paceSecPerKm), unit: "/km")
                StatTile(label: "Logged time", value: Fmt.clock(run.elapsed(at: now).rounded(.down)))
            }
            if let group = run.group, !group.isSocial {
                Text("Shared finish time. Only your active study time earns distance.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if run.isPaused {
                breakStatus(now: now)
            } else if store.state.profile?.strictMode == true {
                Label("Strict mode: leaving Roam for over a minute ends your run.", systemImage: "lock.fill")
                    .font(.caption).foregroundStyle(.secondary)
            } else if run.distractions > 0 {
                Label("Left the app \(run.distractions)×. Stay focused!", systemImage: "eye.slash")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func panel(now: Date) -> some View {
        let fraction = run.fraction(at: now)
        let left = run.breakEndsAt.map { $0.timeIntervalSince(now) } ?? 0
        return VStack(spacing: 12) {
            // The buttons stay in place while the rest can scroll at the largest text sizes.
            FitOrScroll { status(now: now, fraction: fraction) }
            HStack(spacing: 10) {
                Button {
                    if run.isPaused { store.resumeRun() } else { store.pauseRun() }
                } label: {
                    Group {
                        // The word matters more than the icon when only one fits.
                        if typeSize.isAccessibilitySize { Text(run.isPaused ? "Resume" : "Pause") }
                        else { Label(run.isPaused ? "Resume" : "Pause", systemImage: run.isPaused ? "play.fill" : "pause.fill") }
                    }
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(run.group != nil && now >= run.realEndDate)
                Button(role: .destructive) {
                    confirmEnd = true
                } label: {
                    Text(fraction >= 1 ? "Finishing…" : (run.group == nil ? "End run" : "Leave group"))
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                if store.cheatsActive, !marketing {
                    Button {
                        store.cheatFinishRun()
                    } label: {
                        Label("Finish", systemImage: "forward.end.fill").lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(.purple)
                }
            }
        }
        // iOS hides notifications while Roam is open, so a finished break is felt instead.
        // A break that lasts until the group's finish ends in the finish, not a warning.
        // Coming back later is silent, because the notification has already said so.
        .onChange(of: run.isPaused && left <= 0) { _, over in if over, left > -3, run.canExtendBreak { HapticCue.breakOver.play() } }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }
}

/// The runner. Still unless bouncing is turned on in Settings; then it bobs in stride, faster with time warp.
struct RunnerSprite: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(MotionPreferences.avatarMotionKey) private var motionEnabled = MotionPreferences.avatarMotionDefault
    var size: CGFloat = 46
    var warp: Double = 1
    var paused = false

    var body: some View {
        if !MotionPreferences.animatesAvatar(enabled: motionEnabled, reduceMotion: reduceMotion, paused: paused) {
            RunnerDot(size: size)
        } else {
            TimelineView(.animation) { ctx in
                let cadence = min(2.8 * sqrt(max(warp, 1)), 9)
                let t = ctx.date.timeIntervalSinceReferenceDate * cadence
                let stride = abs(sin(t * .pi))
                ZStack {
                    Ellipse()
                        .fill(.black.opacity(0.28))
                        .frame(width: size * (0.75 - 0.15 * stride), height: size * 0.2)
                        .offset(y: size * 0.62)
                    RunnerDot(size: size)
                        .offset(y: -stride * size * 0.2)
                        .rotationEffect(.degrees(sin(t * .pi) * 5))
                }
            }
        }
    }
}

// MARK: - Group runs

struct GroupRunCreateView: View {
    @Environment(AppStore.self) private var store
    @Environment(AccountStore.self) private var account
    @Environment(GroupRunStore.self) private var crew
    @Environment(\.dismiss) private var dismiss
    let defaultKm: Double
    let onCreate: (GroupInvite) -> Void

    @State private var preset: RunPreset = .fiveK
    @State private var minutes: Double = 60
    @State private var startsIn = 2
    @State private var showAccount = false

    private var km: Double { preset.km(pace: store.pace, customMinutes: minutes) }

    /// Nearest ten minutes that the stepper allows; never a zero-length group run.
    static func customMinutes(km: Double, pace: Int) -> Double {
        min(600, max(10, (km * Double(pace) / 60 / 10).rounded() * 10))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Distance") {
                    Picker("Run", selection: $preset) {
                        ForEach(RunPreset.allCases) { Text($0.title).tag($0) }
                    }
                    if preset == .custom {
                        SafeStepper(value: $minutes, bounds: 10...600, step: 10) { Text(Fmt.duration(minutes * 60)) }
                    }
                    LabeledContent("Study time", value: Fmt.duration(store.durationFor(km: km)))
                }
                Section {
                    Picker("Starts in", selection: $startsIn) {
                        ForEach([1, 2, 5, 10, 15, 30], id: \.self) { Text("\($0) min").tag($0) }
                    }
                } footer: {
                    Text("Up to 12 people, one start and finish. Everyone follows their own virtual journey. Group distance adds your contributions; your own distance and study credit stay personal.")
                }
                Section {
                    if let userID = account.session?.user.id {
                        Button {
                            Task {
                                let invite = GroupInvite(id: UUID().uuidString.lowercased(),
                                    host: store.publicName,
                                    start: Date().addingTimeInterval(TimeInterval(startsIn * 60)),
                                    km: (km * 1000).rounded() / 1000, paceSecPerKm: store.pace,
                                    token: UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased())
                                if let created = await crew.create(invite: invite, userID: userID,
                                    origin: store.crewOrigin, destination: store.crewDestination) {
                                    onCreate(created)
                                    dismiss()
                                }
                            }
                        } label: {
                            Text(crew.isBusy ? "Creating…" : "Create group run")
                        }
                        .buttonStyle(.primaryAction).primaryActionRow()
                        .disabled(crew.isBusy)
                    } else {
                        Button("Sign in to create a group") { showAccount = true }
                            .buttonStyle(.primaryAction).primaryActionRow()
                        Text("Accounts give each group member a name and their own progress.").font(.caption)
                    }
                    if let error = crew.errorMessage { Text(error).font(.caption).foregroundStyle(.secondary) }
                } footer: {
                    Text("Joining shares your name, virtual route labels, run status and session progress with people who have the invite. Your study goal stays private.")
                }
            }
            .navigationTitle("Group run")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear {
                if let match = RunPreset.allCases.first(where: { $0 != .custom && abs($0.km(pace: store.pace, customMinutes: 0) - defaultKm) < 0.01 }) {
                    preset = match
                } else {
                    preset = .custom
                    minutes = Self.customMinutes(km: defaultKm, pace: store.pace)
                }
            }
        }
        .sheet(isPresented: $showAccount) {
            NavigationStack { AccountView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showAccount = false } } } }
        }
        .presentationDetents([.medium, .large])
    }
}

struct LobbyView: View {
    @Environment(AppStore.self) private var store
    @Environment(AccountStore.self) private var account
    @Environment(GroupRunStore.self) private var crew
    let invite: GroupInvite
    @State private var showAccount = false
    @State private var showDestination = false

    private var liveHost: String {
        if let session = crew.snapshot?.session, session.matches(invite) { return session.hostName }
        return invite.host
    }
    /// Old invites carry the host's private nickname; pass on the public name once it's known.
    private var publicInvite: GroupInvite {
        var shared = invite
        shared.host = liveHost
        return shared
    }
    private var isHost: Bool {
        if !invite.isSocial { return invite.host == store.publicName }
        return crew.snapshot?.session.matches(invite) == true && crew.snapshot?.session.hostID == store.accountID
    }
    private var canStart: Bool { !invite.isSocial || crew.isJoined(invite) }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date
            ScrollView {
                VStack(spacing: 24) {
                    HStack {
                        Button("Leave") {
                            crew.signInInvite = nil
                            store.lobbyInvite = nil
                            Task {
                                await crew.leave(invite, store: store)
                            }
                        }.disabled(crew.isBusy)
                        Spacer()
                    }
                    VStack(spacing: 6) {
                        Text(isHost ? "Your group run" : "\(liveHost)'s group run").font(.title.bold())
                        Text("\(invite.title) · \(Fmt.duration(invite.duration)) of focus")
                            .foregroundStyle(.secondary)
                        Text(store.state.currentLeg.map { "You'll run toward \($0.to.name)." } ?? "Choose your own destination before joining the run.")
                            .font(.caption).foregroundStyle(.secondary)
                    }

                    status(now: now)
                    if store.state.currentLeg == nil || store.state.currentLeg?.mode == .greatCircle {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Choose where your runner is heading").font(.headline)
                            Text("The group shares a timer. Everyone keeps their own city journey.")
                                .font(.subheadline).foregroundStyle(.secondary)
                            // Joining comes first; this becomes the main action once that's done.
                            if canStart {
                                Button("Choose my destination") { showDestination = true }.buttonStyle(.primaryAction)
                            } else {
                                Button { showDestination = true } label: {
                                    Text("Choose my destination").frame(maxWidth: .infinity)
                                }.buttonStyle(.bordered).controlSize(.large)
                            }
                        }
                    }
                    if invite.isSocial {
                        if canStart {
                            CrewContent(invite: invite)
                        } else {
                            joinCrew
                        }
                    } else {
                        Text("This older invite shares a timer only. Create a new group run to see each other’s progress.")
                            .font(.caption).foregroundStyle(.secondary)
                    }

                    ShareLink(item: publicInvite.url, message: Text(publicInvite.shareMessage)) {
                        Label("Invite friends", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: Int(now.timeIntervalSince1970)) {
                if canStart, store.state.currentLeg != nil, store.state.currentLeg?.mode != .greatCircle,
                   now >= invite.start, now < invite.end, !store.isStartingGroup {
                    Task { await store.startGroupRun(invite) }
                }
            }
        }
        .sheet(isPresented: $showAccount) {
            NavigationStack { AccountView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showAccount = false } } } }
        }
        .sheet(isPresented: $showDestination) { DestinationPicker() }
    }

    private var joinCrew: some View {
        VStack(spacing: 12) {
            Text("Join the starting line").font(.headline)
            Text("Share your username, virtual route labels, run status and session progress with this group. Your study goal stays private.")
                .font(.caption).foregroundStyle(.secondary)
            if let userID = account.session?.user.id {
                Button(crew.isBusy ? "Joining…" : "Join group") {
                    Task { await crew.join(invite, userID: userID, origin: store.crewOrigin, destination: store.crewDestination) }
                }.buttonStyle(.primaryAction).disabled(crew.isBusy || Date() >= invite.end)
            } else {
                Button("Sign in to join") {
                    crew.signInInvite = invite
                    showAccount = true
                }.buttonStyle(.primaryAction)
            }
            if let error = crew.errorMessage { Text(error).font(.caption).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder
    private func status(now: Date) -> some View {
        if now >= invite.end {
            Label("This run already finished.", systemImage: "flag.checkered").font(.headline)
        } else if now < invite.start {
            VStack(spacing: 4) {
                Text("Starts in").font(.headline).foregroundStyle(.secondary)
                Text(Fmt.clock(invite.start.timeIntervalSince(now)))
                    .font(.system(size: 56, weight: .heavy, design: .rounded).monospacedDigit())
                Text("at \(invite.start.formatted(date: .omitted, time: .shortened))").foregroundStyle(.secondary)
            }
        } else if store.state.currentLeg == nil || store.state.currentLeg?.mode == .greatCircle {
            Text("Choose a destination to study for the remaining time.").font(.subheadline)
        } else if canStart {
            ProgressView("Starting…")
        } else {
            Text("Already started. Join for the remaining time.").font(.subheadline)
        }
    }
}
