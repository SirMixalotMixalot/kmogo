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
    /// How much of the map's height the panels leave free.
    @State private var visibleShare: CGFloat = 1
    @State private var satellite = true
    @State private var showStreetView = true
    @State private var bigStreetView = false
    @State private var scene: MKLookAroundScene?
    @State private var lookAroundTask: Task<Void, Never>?
    /// Set when the person turns Street View on, so they hear about it if there's nothing to show.
    @State private var askedForStreetView = false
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
            // The panels are safe area insets, so this space is what they leave free.
            ZStack {
                GeometryReader { free in
                    // Centred on the free space and tall enough to fill the screen, so the runner,
                    // who is always at the middle of the map, is never behind a panel.
                    let height = free.size.height + 2 * max(free.safeAreaInsets.top, free.safeAreaInsets.bottom)
                    map(now: now)
                        .ignoresSafeArea()
                        .frame(width: free.size.width, height: height)
                        .position(x: free.size.width / 2, y: free.size.height / 2)
                        .onChange(of: free.size.height / max(1, height), initial: true) { _, share in visibleShare = max(0.2, share) }
                }
                if follow {
                    RunnerSprite(size: 46, warp: run.warp, paused: run.isPaused)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                }
                if !cleanRun, shownScene == nil {
                    // Side by side when the panels leave too little room for a column.
                    ViewThatFits(in: .vertical) {
                        VStack(spacing: 8) { mapButtons }
                        HStack(spacing: 8) { mapButtons }
                    }
                    .padding(.top, 10).padding(.trailing, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { if !cleanRun { bottomPanels(now: now) } }
            .safeAreaInset(edge: .top, spacing: 0) { if !cleanRun { topPanels(now: now) } }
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
        .alert(run.group == nil ? "End your session early?" : "Leave this group session?", isPresented: $confirmEnd) {
            Button(run.group == nil ? "End session" : "Leave group", role: .destructive) { store.finishRun(completed: false) }
            Button(run.group == nil ? (run.isPaused ? "Keep paused" : "Keep studying") : "Stay in group", role: .cancel) {}
        } message: {
            Text(run.group == nil ? "You keep your study time and distance, but earn half the coins." : "Only you will leave. Your friends’ timers continue. You keep your study time and distance, but earn half the coins.")
        }
        .sheet(item: $browsing) { InteractiveStreetView(scene: $0.scene).timeLapseIndicator() }
    }

    /// The Street View card only appears when there's really something to see.
    private var shownScene: MKLookAroundScene? { showStreetView ? scene : nil }

    private func topPanels(now: Date) -> some View {
        VStack(spacing: 10) {
            header
            #if targetEnvironment(simulator)
            if let blocker = store.appBlocker, let end = blocker.demoBlockingUntil, end > now {
                Label("Demo blocking active · \(blocker.demoApps.count) sample \(blocker.demoApps.count == 1 ? "app" : "apps")", systemImage: "hand.raised.fill")
                    .font(.caption.bold()).mapPanel(padding: 10)
            }
            #endif
            if let shownScene {
                HStack(alignment: .top, spacing: 10) {
                    streetViewCard(shownScene)
                    VStack(spacing: 8) { mapButtons }
                }
            }
        }
        .padding(.horizontal, 12)
    }

    private func bottomPanels(now: Date) -> some View {
        VStack(spacing: 10) {
            if let invite = run.group, invite.isSocial { CrewButton(invite: invite) }
            panel(now: now).layoutPriority(1)
        }
        // Floats above the panels, so a passing message doesn't move the map.
        .overlay(alignment: .top) {
            ZStack {
                if let toast { Text(toast).font(.subheadline.bold()).mapPanel(padding: 12).fixedSize().transition(.opacity) }
            }
            .frame(height: 0, alignment: .bottom).offset(y: -10)
        }
        .padding(.horizontal, 12).padding(.bottom, 8)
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

        let whole = Int(run.distanceKm(at: now) + 1e-6)
        if whole > lastWholeKm, lastWholeKm >= 0 {
            // The last kilometre is felt as the finish.
            if Double(whole) < run.plannedKm - 1e-6 { HapticCue.kilometre.play() }
            showToast("🎉 \(whole) km done")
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
            if let found {
                withAnimation(scene == nil && !reduceMotion ? .easeInOut(duration: 0.2) : nil) { scene = found }
            } else if askedForStreetView {
                showToast("No Street View here")
                AccessibilityNotification.Announcement("No Street View here").post()
            }
            askedForStreetView = false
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
        // Extra height, so both ends of the route clear the panels.
        let route = run.route.boundingMapRect(padding: 0.3, minSize: 1_200)
        let hidden = route.height * (1 / visibleShare - 1)
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.8)) { camera = .rect(route.insetBy(dx: 0, dy: -hidden / 2)) }
    }

    // MARK: - Map

    private func map(now: Date) -> some View {
        let done = run.donePath(at: now, track: track)
        let ahead = run.aheadPath(at: now, track: track)
        let here = run.coordinate(at: now, track: track)
        return Map(position: $camera) {
            if let leg {
                MapPolyline(coordinates: leg.path.clCoordinates)
                    .stroke(Theme.ahead.opacity(0.7), style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [2, 7]))
            }
            MapPolyline(coordinates: ahead.clCoordinates)
                .stroke(satellite ? .white.opacity(0.9) : Theme.ahead, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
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
        .mapControls {} // The map turns with the runner, so a compass would never sit still.
        .onMapCameraChange(frequency: .onEnd) { ctx in
            // Remember the user's pinch-zoom level while following.
            if follow { followDistance = min(max(ctx.camera.distance, 150), 5_000) }
        }
        .keepsMapUntilSettled()
    }

    // MARK: - Overlays

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(.headline, design: .rounded, weight: .bold)).lineLimit(1)
                if let streetName {
                    Text("Now on \(streetName)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        .contentTransition(.opacity)
                }
            }
            .minimumScaleFactor(typeSize.isAccessibilitySize ? 0.5 : 0.8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if store.cheatsActive, !marketing {
                Button { store.cheatFinishRun() } label: { Label("Finish", systemImage: "forward.end.fill") }
                    .buttonStyle(.smallAction)
                    .padding(.vertical, -8) // Keeps the panel slim around its full tap target.
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
        }
        .mapPanel(padding: 12)
    }

    @ViewBuilder private var mapButtons: some View {
        Button {
            follow.toggle()
            if follow { update(now: .now) } else { overview() }
        } label: { Label("Follow runner", systemImage: follow ? "location.fill" : "location") }
            .buttonStyle(.mapControl).accessibilityValue(follow ? "On" : "Off")
        Button { satellite.toggle() } label: { Label("Satellite map", systemImage: satellite ? "globe.americas.fill" : "map") }
            .buttonStyle(.mapControl).accessibilityValue(satellite ? "On" : "Off")
        Button { toggleStreetView() } label: { Label("Street View", systemImage: showStreetView ? "binoculars.fill" : "binoculars") }
            .buttonStyle(.mapControl).accessibilityValue(showStreetView ? "On" : "Off")
    }

    private func toggleStreetView() {
        lookAroundTask?.cancel()
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            showStreetView.toggle()
            bigStreetView = false
            scene = nil // The runner has moved on from the last picture.
        }
        askedForStreetView = showStreetView
        if showStreetView { lookupKm = -1; lastLookup = .distantPast }
    }

    private var title: String {
        if let host = run.group?.host {
            return host == store.publicName ? "Group session" : "Group session with \(host)"
        }
        if let leg { return "\(leg.from.name) → \(leg.to.name)" }
        return "Study session"
    }

    private func streetViewCard(_ scene: MKLookAroundScene) -> some View {
        StableLookAroundPreview(scene: scene)
            .transaction { $0.animation = nil }
            .frame(height: bigStreetView ? 260 : 148) // As tall as the buttons beside it.
            .clipShape(.surface)
            .overlay(alignment: .top) {
                HStack {
                    // Hold this scene stable while browsing. Live route updates stay in the card.
                    Button { browsing = BrowsingScene(scene: scene) } label: {
                        Label("Look around", systemImage: "viewfinder")
                    }
                    .buttonStyle(.smallAction)
                    Spacer(minLength: 0)
                    Button {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { bigStreetView.toggle() }
                    } label: {
                        Label(bigStreetView ? "Shrink Street View" : "Expand Street View",
                              systemImage: bigStreetView ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    }
                    .buttonStyle(.mapControl)
                }
                .padding(8)
                // These controls sit on a fixed-height picture, so they stop growing before they cover it.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
            .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
            .transition(.opacity)
    }

    @ViewBuilder private func breakStatus(now: Date) -> some View {
        let left = run.breakEndsAt.map { $0.timeIntervalSince(now) } ?? 0
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            Text(left > 0 && store.appBlocker?.isOn == true ? "Your selected apps are available." : "No study time counts until you resume.")
                .font(.caption).foregroundStyle(.secondary)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            if run.canExtendBreak {
                Button("+5 min") { store.extendBreak() }
                    .buttonStyle(.smallAction)
                    .accessibilityLabel("Add 5 minutes to this break")
            }
        }
    }

    private func status(now: Date, fraction: Double) -> some View {
        VStack(spacing: 12) {
            RunTimer(run: run, now: now, showsWarp: !marketing)
            LegProgressBar(fraction: fraction)
            RunGoalRow(goal: run.studyGoal) {
                if run.studyGoal == nil { store.goalPromptRunID = run.id } else { editingGoal = true }
            }
            StatTiles {
                StatTile(label: "Distance", value: Fmt.km(run.distanceKm(at: now)), unit: "/ \(Fmt.km(run.plannedKm, digits: 1)) km")
                StatTile(label: "Studied", value: Fmt.clock(run.elapsed(at: now).rounded(.down)))
            }
            if let group = run.group, !group.isSocial {
                Text("Shared finish time. Only your active study time earns distance.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if run.isPaused {
                breakStatus(now: now)
            } else if store.state.profile?.strictMode == true {
                Label("Strict mode: leaving Roam for over a minute ends your session.", systemImage: "lock.fill")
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
            // The buttons, and any recording, stay in place while the rest can scroll at the largest text sizes.
            FitOrScroll { status(now: now, fraction: fraction) }
            TimeLapseControl()
            HStack(spacing: 10) {
                Button {
                    if run.isPaused { store.resumeRun() } else { store.pauseRun() }
                } label: {
                    Group {
                        // The word matters more than the icon when only one fits.
                        if typeSize.isAccessibilitySize { Text(run.isPaused ? "Resume" : "Pause") }
                        else { Label(run.isPaused ? "Resume" : "Pause", systemImage: run.isPaused ? "play.fill" : "pause.fill") }
                    }
                    .lineLimit(1).minimumScaleFactor(0.5)
                }
                .buttonStyle(.primaryAction)
                .disabled(run.group != nil && now >= run.realEndDate)
                Button { confirmEnd = true } label: {
                    Group {
                        if fraction >= 1 { Text("Finishing…") }
                        else if typeSize.isAccessibilitySize {
                            Text(run.group == nil ? "End" : "Leave").font(.system(.title3, design: .rounded, weight: .bold))
                                .accessibilityLabel(run.group == nil ? "End session" : "Leave group")
                        } else { Text(run.group == nil ? "End session" : "Leave group") }
                    }
                    .lineLimit(1).minimumScaleFactor(0.5)
                }
                .buttonStyle(.secondaryAction)
            }
            // Past this size one word would shrink to fit and the other wouldn't, leaving two heights.
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
        // iOS hides notifications while Roam is open, so a finished break is felt instead.
        // A break that lasts until the group's finish ends in the finish, not a warning.
        // Coming back later is silent, because the notification has already said so.
        .onChange(of: run.isPaused && left <= 0) { _, over in if over, left > -3, run.canExtendBreak { HapticCue.breakOver.play() } }
        .mapPanel()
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

// MARK: - Group sessions

struct GroupRunCreateView: View {
    @Environment(AppStore.self) private var store
    @Environment(AccountStore.self) private var account
    @Environment(GroupRunStore.self) private var crew
    @Environment(\.dismiss) private var dismiss
    let defaultKm: Double
    let onCreate: (GroupInvite) -> Void

    /// The one place that says what a group can see, for whoever starts it and whoever joins.
    static let sharingNote = "Everyone with the invite can see your username, route, study time and whether you’re studying. Your study goal stays private."

    @State private var preset: RunPreset = .twentyFive
    @State private var minutes: Double = 60
    @State private var startsIn = 2
    @State private var showAccount = false

    private var km: Double { preset.km(pace: store.pace, customMinutes: minutes) }

    /// Nearest ten minutes that the stepper allows; never a zero-length group session.
    static func customMinutes(km: Double, pace: Int) -> Double {
        min(600, max(10, (km * Double(pace) / 60 / 10).rounded() * 10))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Length", selection: $preset) {
                        ForEach(RunPreset.studyChoices) { Text($0.title).tag($0) }
                    }
                    if preset == .custom {
                        SafeStepper(value: $minutes, bounds: 10...600, step: 10) { LabeledContent("Study time", value: Fmt.duration(minutes * 60)) }
                    }
                    if preset != .custom { LabeledContent("Study time", value: Fmt.duration(store.durationFor(km: km))) }
                }
                Section {
                    Picker("Starts in", selection: $startsIn) {
                        ForEach([1, 2, 5, 10, 15, 30], id: \.self) { Text("\($0) min").tag($0) }
                    }
                } footer: {
                    Text("Up to 12 people start and finish together. Everyone moves along their own route.")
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
                            Text(crew.isBusy ? "Creating…" : "Create group")
                        }
                        .buttonStyle(.primaryAction).primaryActionRow()
                        .disabled(crew.isBusy)
                    } else {
                        Button("Sign in to create a group") { showAccount = true }
                            .buttonStyle(.primaryAction).primaryActionRow()
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if let error = crew.errorMessage { Text(error).foregroundStyle(Theme.danger) }
                        Text(Self.sharingNote)
                    }
                    .padding(.top, 8)
                }
            }
            .roamPage()
            .navigationTitle("Study with a group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear {
                if let match = RunPreset.studyChoices.first(where: { $0 != .custom && abs($0.km(pace: store.pace, customMinutes: 0) - defaultKm) < 0.01 }) {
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
    private var needsDestination: Bool { store.state.currentLeg == nil || store.state.currentLeg?.mode == .greatCircle }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date
            ScrollView {
                VStack(spacing: 20) {
                    Button("Leave") {
                        crew.signInInvite = nil
                        store.lobbyInvite = nil
                        Task { await crew.leave(invite, store: store) }
                    }
                    .buttonStyle(.smallAction).disabled(crew.isBusy)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(spacing: 6) {
                        Text(isHost ? "Your group session" : "\(liveHost)’s group session")
                            .font(.system(.title, design: .rounded, weight: .heavy))
                        Text("\(Fmt.duration(invite.duration)) of study · \(Fmt.km(invite.km, digits: 1)) km")
                            .foregroundStyle(.secondary)
                        if let leg = store.state.currentLeg {
                            Text("You’re heading to \(leg.to.name).").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .multilineTextAlignment(.center)

                    status(now: now)
                    if invite.isSocial, !canStart { joinCrew }
                    if needsDestination {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Where are you heading?").sectionTitle()
                            Text("You share a timer. Everyone keeps their own route.")
                                .font(.subheadline).foregroundStyle(.secondary)
                            // Joining comes first; this becomes the main action once that's done.
                            action("Choose my destination", symbol: "flag.checkered", isMain: canStart) { showDestination = true }
                        }
                        .card()
                    }
                    if !invite.isSocial {
                        Text("This older invite shares a timer only. Create a new group to see each other’s progress.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else if canStart {
                        CrewContent(invite: invite)
                    }

                    let invitation = ShareLink(item: publicInvite.url, message: Text(publicInvite.shareMessage)) {
                        Label("Invite friends", systemImage: "square.and.arrow.up")
                    }
                    if canStart, !needsDestination { invitation.buttonStyle(.primaryAction) } else { invitation.buttonStyle(.secondaryAction) }
                }
                .padding()
            }
            .roamPage()
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: Int(now.timeIntervalSince1970)) {
                if canStart, !needsDestination,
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

    @ViewBuilder
    private func action(_ title: String, symbol: String, isMain: Bool, perform: @escaping () -> Void) -> some View {
        let button = Button(action: perform) { Label(title, systemImage: symbol) }
        if isMain { button.buttonStyle(.primaryAction) } else { button.buttonStyle(.secondaryAction) }
    }

    private var joinCrew: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Join this group").sectionTitle()
            Text(GroupRunCreateView.sharingNote).font(.subheadline).foregroundStyle(.secondary)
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
        .card()
    }

    @ViewBuilder
    private func status(now: Date) -> some View {
        if now >= invite.end {
            Label("This session already finished.", systemImage: "flag.checkered").font(.headline)
        } else if now < invite.start {
            VStack(spacing: 4) {
                Text("Starts in").font(.headline).foregroundStyle(.secondary)
                Text(Fmt.clock(invite.start.timeIntervalSince(now)))
                    .font(.system(size: 56, weight: .heavy, design: .rounded).monospacedDigit())
                Text("at \(invite.start.formatted(date: .omitted, time: .shortened))").foregroundStyle(.secondary)
            }
        } else if needsDestination {
            Text("Choose a city to study for the remaining time.").font(.subheadline)
        } else if canStart {
            ProgressView("Starting…")
        } else {
            Text("Already started. Join for the remaining time.").font(.subheadline)
        }
    }
}
