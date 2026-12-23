import SwiftUI

@main
struct RoamApp: App {
    @State private var store = AppStore(fileURL: RoamApp.isTesting ? nil : AppStore.defaultURL,
                                        notificationsEnabled: !RoamApp.isTesting)
    @State private var account = AccountStore()
    @State private var crew = GroupRunStore()

    init() {
        if !RoamApp.isTesting { Diagnostics.shared.start() }
    }

    nonisolated static var isTesting: Bool { ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(account)
                .environment(crew)
                .tint(Theme.orange)
        }
    }
}

enum Theme {
    static let orange = Color(red: 1.0, green: 0.42, blue: 0.17)
    /// Deeper orange for filled buttons, so white text on it meets the 4.5:1 contrast guideline.
    static let action = Color(uiColor: uiAction)
    static let uiAction = UIColor(red: 0.80, green: 0.26, blue: 0.03, alpha: 1)
    static let uiOrange = UIColor(red: 1.0, green: 0.42, blue: 0.17, alpha: 1)
    static let night = Color(red: 0.05, green: 0.06, blue: 0.09)
    static let dusk = Color(red: 0.13, green: 0.10, blue: 0.20)
}

/// Whether a signed-in person must finish account setup before using the app.
enum IdentityGate: Equatable {
    case open, account, username

    static func resolve(hasSession: Bool, profileLoaded: Bool, username: String?, cachedUsername: String?,
                        hasJourney: Bool, hasOpenRun: Bool) -> IdentityGate {
        // Never hide a running timer, or the recap it just produced, behind account setup.
        guard hasSession, !hasOpenRun else { return .open }
        // Ask for a username only once the server confirms there isn't one. An existing
        // runner who updates while offline keeps their journey and is asked later.
        if profileLoaded { return username == nil ? .username : .open }
        return cachedUsername == nil && !hasJourney ? .account : .open
    }
}

struct RootView: View {
    @State private var blocker = AppBlocker.shared
    @State private var runActivity = RunLiveActivityController()
    @State private var lockWatcher = PhoneLockWatcher()
    @State private var pendingProfile: ProfileLink?
    @Environment(AppStore.self) private var store
    @Environment(AccountStore.self) private var account
    @Environment(GroupRunStore.self) private var crew
    @Environment(\.scenePhase) private var scenePhase

    private var identityGate: IdentityGate {
        .resolve(hasSession: account.session != nil, profileLoaded: account.profile != nil,
                 username: account.profile?.username, cachedUsername: store.publicUsername,
                 hasJourney: store.state.profile != nil,
                 hasOpenRun: store.state.activeRun != nil || store.finishedRunID != nil)
    }

    private var showFlow: Binding<Bool> {
        Binding(
            get: { !account.isOpeningRecoveryLink && !account.isRecoveringPassword
                && identityGate == .open
                && (store.state.activeRun != nil || store.finishedRunID != nil || store.lobbyInvite != nil) },
            set: { if !$0 { store.finishedRunID = nil; store.lobbyInvite = nil } }
        )
    }

    private var profilePresentation: Binding<ProfileLink?> {
        Binding(
            get: {
                guard !showFlow.wrappedValue, !account.isOpeningRecoveryLink, !account.isRecoveringPassword,
                      identityGate == .open,
                      !account.isRestoring || RoamApp.isTesting else { return nil }
                return pendingProfile
            },
            set: { pendingProfile = $0 }
        )
    }

    var body: some View {
        Group {
            if account.isOpeningRecoveryLink {
                ProgressView("Verifying reset link…")
            } else if account.isRecoveringPassword {
                PasswordRecoveryView()
            } else if let message = account.journeyError {
                ContentUnavailableView {
                    Label("Couldn’t open your journey", systemImage: "externaldrive.badge.exclamationmark")
                } description: {
                    Text(message)
                } actions: {
                    Button("Try again") { Task { await account.retryJourney(store: store) } }
                    DiagnosticsButton()
                }
            } else if account.isRestoring && !RoamApp.isTesting {
                ProgressView("Opening Roam…")
            } else if identityGate == .account {
                NavigationStack { AccountView() }
            } else if identityGate == .username {
                UsernameEditorView(isRequired: true)
            } else if store.state.profile == nil {
                OnboardingView()
            } else {
                MainTabs()
            }
        }
        // Lobby → running → summary all live in one full-screen flow so presentations never collide.
        .fullScreenCover(isPresented: showFlow) {
            RunFlowView().environment(store).tint(Theme.orange)
        }
        .sheet(item: profilePresentation) { link in
            NavigationStack {
                FriendProfileView(username: link.username)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { pendingProfile = nil }
                        }
                    }
            }
        }
        .journeyHaptics(store.hapticMoment)
        .recordsTimeLapses(of: store)
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                store.appDidBackground()
                if store.state.activeRun?.backgroundedAt != nil {
                    lockWatcher.start {
                        store.phoneDidLock()
                        synchronizeRunActivity()
                    }
                }
            case .active:
                lockWatcher.stop()
                store.appDidBecomeActive()
            default: break
            }
            if !RoamApp.isTesting { blocker.scenePhaseChanged(to: phase) }
            synchronizeRunActivity()
        }
        .onChange(of: store.state.activeRun) { old, new in
            synchronizeRunActivity()
            guard !RoamApp.isTesting else { return }
            Task {
                if let new { await crew.publish(run: new, store: store) }
                else if let old { await crew.finish(run: old, record: store.state.runs.first, store: store) }
            }
        }
        .onChange(of: store.accountID, initial: true) { _, id in
            crew.useAccount(id)
            resumeCrewInviteAfterSignIn()
            synchronizeRunActivity()
        }
        .onChange(of: store.state.profile) { _, _ in resumeCrewInviteAfterSignIn() }
        .onChange(of: account.profile?.username) { _, _ in resumeCrewInviteAfterSignIn() }
        .onChange(of: store.runActivityCompletion) { _, _ in synchronizeRunActivity() }
        .onChange(of: account.isRestoring) { _, restoring in
            guard !restoring else { return }
            if !RoamApp.isTesting { store.synchronizeRunServices() }
            synchronizeRunActivity()
        }
        .modifier(BlockingErrorAlert(active: !showFlow.wrappedValue))
        .onOpenURL { url in
            if let profile = ProfileLink(url: url) {
                pendingProfile = profile
                return
            }
            if AccountRecovery.isCallback(url) {
                Task { await account.openPasswordRecovery(url, store: store) }
                return
            }
            if url.host == "group", GroupInvite(url: url) == nil { Diagnostics.record(.openLink, .invalidLink) }
            guard let invite = GroupInvite(url: url), store.state.activeRun == nil,
                  store.state.profile != nil else { return }
            store.finishedRunID = nil
            store.lobbyInvite = invite
        }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            if let url = activity.webpageURL, let profile = ProfileLink(url: url) { pendingProfile = profile }
        }
        .alert("Couldn’t open reset link", isPresented: Binding(
            get: { account.recoveryLinkError != nil },
            set: { if !$0 { account.recoveryLinkError = nil } })) {
                Button("OK") { account.recoveryLinkError = nil }
            } message: { Text(account.recoveryLinkError ?? "") }
        .task {
            #if DEBUG
            await store.seedDemoIfRequested()
            #endif
            store.appDidBecomeActive()
            if !RoamApp.isTesting {
                store.appBlocker = .shared
                blocker.restoreAccess()
                // A signed-in runner's journey isn't loaded yet. Its run may still be going, so don't unblock apps early.
                if !account.isRestoring { store.synchronizeRunServices() }
                synchronizeRunActivity()
            }
        }
        .task {
            guard !RoamApp.isTesting else { return }
            await account.observeAuth(store: store)
        }
        .task { store.cheatsAllowed = await BuildChannel.isPrerelease() }
        .task(id: scenePhase) {
            guard scenePhase == .active, !RoamApp.isTesting else { return }
            while !Task.isCancelled {
                await account.refresh(store: store)
                do { try await Task.sleep(for: .seconds(15)) }
                catch { break }
            }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active, !RoamApp.isTesting else { return }
            while !Task.isCancelled {
                await crew.poll(store: store)
                do { try await Task.sleep(for: .seconds(store.lobbyInvite == nil ? 10 : 5)) }
                catch { break }
            }
        }
        .onChange(of: store.state.profile?.name) { _, _ in
            Task { await account.refresh(store: store) }
        }
        .onChange(of: store.state.runs.count) { _, _ in
            Task { await account.refresh(store: store) }
        }
    }

    private func synchronizeRunActivity() {
        guard !RoamApp.isTesting, !account.isRestoring else { return }
        let presentation = store.state.activeRun.map {
            RunActivityPresentation(run: $0, destination: store.state.currentLeg?.to.name,
                                    strict: store.state.profile?.strictMode == true)
        }
        runActivity.synchronize(presentation, completion: store.runActivityCompletion)
    }

    private func resumeCrewInviteAfterSignIn() {
        guard store.accountID != nil, account.profile?.username != nil || store.publicUsername != nil,
              store.state.profile != nil, let invite = crew.signInInvite else { return }
        crew.signInInvite = nil
        if store.state.activeRun == nil, Date() < invite.end { store.lobbyInvite = invite }
    }
}

struct RunFlowView: View {
    @Environment(AppStore.self) private var store

    private var asksForGoal: Bool { store.goalPromptRunID != nil && store.goalPromptRunID == store.state.activeRun?.id }

    var body: some View {
        Group {
            if let run = store.state.activeRun {
                ActiveRunView(run: run)
            } else if let id = store.finishedRunID, let record = store.run(id: id) {
                RunSummaryView(record: record, arrivedCity: store.arrivedCity, isNew: true) {
                    store.finishedRunID = nil
                    store.arrivedCity = nil
                }
            } else if let invite = store.lobbyInvite {
                LobbyView(invite: invite)
            } else {
                Color.clear
            }
        }
        .animation(.default, value: store.state.activeRun == nil)
        .sheet(isPresented: Binding(
            get: { asksForGoal },
            set: { if !$0 { store.goalPromptRunID = nil } })) {
                if let id = store.goalPromptRunID { StudyGoalPrompt(runID: id) }
            }
            .modifier(BlockingErrorAlert(active: !asksForGoal))
    }
}

/// Shown by whichever screen is in front: an alert from behind a run would close the run.
private struct BlockingErrorAlert: ViewModifier {
    let active: Bool
    @State private var blocker = AppBlocker.shared

    func body(content: Content) -> some View {
        content.alert("App blocking", isPresented: Binding(
            get: { active && blocker.errorMessage != nil },
            set: { if !$0 && active { blocker.errorMessage = nil } })) {
                Button("OK") { blocker.errorMessage = nil }
            } message: { Text(blocker.errorMessage ?? "") }
    }
}

struct MainTabs: View {
    @State private var tab = MainTabs.initialTab

    /// DEBUG: `-tab N` opens a specific tab (handy for screenshots).
    private static var initialTab: Int {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-tab"), i + 1 < args.count else { return 0 }
        return Int(args[i + 1]) ?? 0
    }

    var body: some View {
        TabView(selection: $tab) {
            RunSetupView()
                .tabItem { Label("Run", systemImage: "figure.run") }.tag(0)
            JourneyView()
                .tabItem { Label("Journey", systemImage: "map.fill") }.tag(1)
            ShopView()
                .tabItem { Label("Shop", systemImage: "ticket.fill") }.tag(2)
            PassportView()
                .tabItem { Label("Passport", systemImage: "person.crop.square.filled.and.at.rectangle") }.tag(3)
            FriendsView(onOpenJourney: { tab = 1 })
                .tabItem { Label("Friends", systemImage: "person.2.fill") }.tag(4)
        }
    }
}

// MARK: - Shared components

struct CoinBadge: View {
    let coins: Int
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "circle.hexagongrid.fill").foregroundStyle(.yellow)
            Text("\(coins)").font(.subheadline.bold().monospacedDigit()).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.thinMaterial, in: Capsule())
        .accessibilityElement()
        .accessibilityLabel("\(coins) \(coins == 1 ? "coin" : "coins")")
    }
}

/// Stats side by side, or one per line once large text would squeeze them.
struct StatTiles<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder var content: Content

    var body: some View {
        if typeSize.isAccessibilitySize { VStack(alignment: .leading, spacing: 10) { content } }
        else { HStack(alignment: .top) { content } }
    }
}

/// Content at its natural height, or scrolling when large text makes it taller than the space it has.
struct FitOrScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
    }
}

struct StatTile: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let label: String
    let value: String
    var unit: String? = nil

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) { title; Spacer(minLength: 0); number }
                    VStack(alignment: .leading, spacing: 2) { title; number }
                }
            } else {
                VStack(alignment: .leading, spacing: 2) { title; number }
            }
        }
        // A number that wraps or loses its end is worse than a smaller one.
        .lineLimit(1).minimumScaleFactor(0.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var title: some View {
        Text(label.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
    }

    private var number: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value).font(.title3.bold().monospacedDigit())
            if let unit { Text(unit).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

struct LegProgressBar: View {
    let fraction: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(Theme.orange).frame(width: max(8, geo.size.width * fraction))
            }
        }
        .frame(height: 8)
    }
}
