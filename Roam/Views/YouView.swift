import SwiftUI

/// Everything about you: one name, your picture, your history and your settings.
struct YouView: View {
    @Environment(AppStore.self) private var store
    @Environment(AccountStore.self) private var account
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selected: RunRecord?
    @State private var showSettings = false
    @State private var showAccount = false
    @State private var showCities = false
    @State private var showUsernameEditor = false

    var body: some View {
        NavigationStack {
            List {
                Section { header }
                Section {
                    ForEach(store.state.runs.sorted { $0.startDate > $1.startDate }.prefix(3)) { run in
                        Button { selected = run } label: { StudySessionRow(run: run) }.foregroundStyle(.primary)
                    }
                    NavigationLink { StudySessionsView() } label: {
                        RowLabel(Self.historyTitle(count: store.state.runs.count), systemImage: "chart.bar.fill")
                    }
                } header: { Text("Study history").sectionTitle() }

                if let profile = account.profile, account.session != nil { profileSection(profile) }
                if account.session == nil {
                    Section {
                        Button("Sign in or create an account") { showAccount = true }
                            .buttonStyle(.secondaryAction).primaryActionRow()
                    } footer: {
                        Text("Optional. An account lets you add friends and join the weekly board.")
                    }
                }

                Section {
                    Button { showCities = true } label: {
                        LabeledContent {
                            HStack(spacing: 8) {
                                Text("\(store.state.cities.count) of \(Cities.all.count) cities")
                                RowChevron()
                            }
                        } label: {
                            RowLabel("Passport", systemImage: "checkmark.seal.fill")
                        }
                    }.foregroundStyle(.primary)
                    if account.session != nil {
                        NavigationLink { AccountView() } label: { RowLabel("Account", systemImage: "key.fill") }
                    }
                    Button { showSettings = true } label: { HStack { RowLabel("Settings", systemImage: "gearshape.fill"); Spacer(); RowChevron() } }
                        .foregroundStyle(.primary)
                }
            }
            .roamPage()
            .navigationTitle("You")
            .navigationDestination(isPresented: $showAccount) { AccountView() }
            .sheet(item: $selected) { run in
                RunSummaryView(record: store.run(id: run.id) ?? run, isNew: false) { selected = nil }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(isPresented: $showCities) { CitiesView() }
            .sheet(isPresented: $showUsernameEditor) { UsernameEditorView() }
        }
    }

    static func historyTitle(count: Int) -> String {
        count == 0 ? "Your study sessions" : count == 1 ? "View your session" : "View all \(count) sessions"
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            NavigationLink { RunnerAvatarPicker() } label: {
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                          : AnyLayout(HStackLayout(spacing: 14))
                layout {
                    RunnerDot(size: 72)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "pencil.circle.fill").font(.system(size: 22))
                                .symbolRenderingMode(.palette).foregroundStyle(.white, Theme.action)
                                .offset(x: 4, y: 4)
                        }
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.shownName).cardTitle().lineLimit(1).minimumScaleFactor(0.6)
                        Text("Change photo or runner").fixedSize(horizontal: false, vertical: true).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    }
                }
            }
            StatTiles {
                StatTile(label: "Studied", value: StudyTotals.text(store.totalStudyTime))
                StatTile(label: "Travelled", value: Fmt.km(store.totalKm, digits: 1), unit: "km")
                StatTile(label: "Longest", value: store.longestRun.map { StudyTotals.text($0.duration) } ?? "—")
            }
        }
        .padding(.vertical, 6)
    }

    private func profileSection(_ profile: CloudProfile) -> some View {
        Section {
            Button { showUsernameEditor = true } label: {
                LabeledContent { Text(profile.username.map { "@\($0)" } ?? "Choose one") } label: { RowLabel("Username", systemImage: "at") }
            }.foregroundStyle(.primary)
            if let username = profile.username, let link = ProfileLink(username: username) {
                ShareLink(item: link.url) { RowLabel("Share your profile", systemImage: "square.and.arrow.up") }
                    .foregroundStyle(.primary)
            }
            Toggle(isOn: Binding(
                get: { account.profile?.shareProgress ?? false },
                set: { enabled in Task { await account.setSharing(enabled, store: store) } })) {
                    RowLabel("Share progress with friends", systemImage: "person.2.fill")
                }
                .disabled(account.isBusy)
            AccountFeedback()
        } header: {
            Text("Profile").sectionTitle()
        } footer: {
            Text("Accepted friends see your place on the map, study time, distance and collected cities. Your sessions and goals stay private.")
        }
    }
}

struct SettingsView: View {
    @AppStorage(MotionPreferences.avatarMotionKey) private var avatarMotion = MotionPreferences.avatarMotionDefault
    @AppStorage(HapticPreferences.enabledKey) private var haptics = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppStore.self) private var store
    @Environment(AccountStore.self) private var account: AccountStore?
    @Environment(\.dismiss) private var dismiss
    @State var confirmReset = false
    @State private var code = ""
    @State private var codeRejected = false
    @State private var addingRuns = false

    @ViewBuilder private var cheatSection: some View {
        if store.cheatsActive {
            Section {
                Picker("Time warp", selection: Binding(
                    get: { store.state.cheats.warp },
                    set: { store.state.cheats.warp = $0 })) {
                    Text("Off").tag(1.0)
                    Text("10×").tag(10.0)
                    Text("60×").tag(60.0)
                    Text("300×").tag(300.0)
                }
                Button("+1,000 coins") { store.cheatAddCoins() }
                Button("Teleport to destination") { store.cheatTeleport() }
                    .disabled(store.state.currentLeg == nil || store.state.activeRun != nil)
                Button {
                    addingRuns = true
                    Task {
                        await store.addSampleRuns()
                        addingRuns = false
                    }
                } label: {
                    HStack {
                        Text("Add a week of sample sessions")
                        if addingRuns { Spacer(); ProgressView() }
                    }
                }
                .disabled(addingRuns || store.state.activeRun != nil)
                Button("Disable cheats", role: .destructive) { store.state.cheats = Cheats() }
            } header: {
                Text("Cheats 🕹️")
            } footer: {
                Text("Time warp speeds up new solo sessions (30 minutes takes 30 s at 60×) but records the full study time. During a session, a Finish button completes it instantly.")
            }
        } else {
            Section {
                HStack {
                    TextField("Enter code", text: $code)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .onSubmit(redeem)
                    Button("Redeem", action: redeem).disabled(code.isEmpty)
                }
            } header: {
                Text("Cheat code")
            } footer: {
                if codeRejected { Text("Nice try. That's not it.").foregroundStyle(Theme.danger) }
            }
        }
    }

    static func resetMessage(onWeeklyBoard: Bool) -> String {
        let message = "Your sessions, cities, and coins will be erased."
        guard onWeeklyBoard else { return message }
        return message + " Time already on the weekly board stays until it resets on Monday, unless you leave the board."
    }

    private func redeem() {
        codeRejected = !store.redeem(code: code)
        if !codeRejected { code = "" }
    }

    var body: some View {
        NavigationStack {
            Form {
                if store.canChangeStartCity, let start = store.state.currentCity {
                    Section {
                        NavigationLink {
                            StartCityPicker(selected: start) { store.changeStartCity(to: $0) }
                        } label: {
                            LabeledContent("Starting city", value: "\(start.emoji) \(start.name)")
                        }
                    } footer: {
                        Text("You can change this until your first session or ride. A route you’ve already planned will be cleared.")
                    }
                }
                Section { AppBlockingView() } header: { Text("App blocking").sectionTitle() }
                Section {
                    Toggle("Strict mode", isOn: Binding(
                        get: { store.state.profile?.strictMode ?? false },
                        set: { v in store.updateProfile { $0.strictMode = v } }))
                } footer: {
                    Text("Strict mode ends a session when Roam sees you’ve left for more than a minute. Locking your phone is usually fine if it asks for a passcode right away, but Roam can’t always tell locking from leaving.")
                }
                Section {
                    Toggle("Let your runner bounce", isOn: $avatarMotion)
                } header: {
                    Text("Motion").sectionTitle()
                } footer: {
                    Text(reduceMotion ? "iOS Reduce Motion is on, so your runner stays still. Your timer and journey progress normally." : "Your runner stays still during sessions so it doesn’t distract you. Turn this on if you’d like it to bob and tilt.")
                }
                Section {
                    Toggle("Haptic feedback", isOn: $haptics)
                } footer: {
                    Text("Small taps when you start, pause, pass a kilometre or finish a session, when a break ends, and when you set a destination or take a ride.")
                }
                Section {
                    PacePicker(pace: Binding(
                        get: { store.pace },
                        set: { v in store.updateProfile { $0.paceSecPerKm = v } }))
                } header: {
                    Text("Travel speed").sectionTitle()
                } footer: {
                    Text("How far your runner goes while you study. Slower makes each trip take more study time. Roam never uses your location.")
                }
                if store.cheatsAllowed { cheatSection }
                Section {
                    Button("Reset all progress", role: .destructive) { confirmReset = true }
                }
            }
            .roamPage()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .alert("Reset everything?", isPresented: $confirmReset) {
                Button("Cancel", role: .cancel) {}
                Button("Reset", role: .destructive) {
                    store.resetProgress()
                    dismiss()
                }
            } message: {
                Text(Self.resetMessage(onWeeklyBoard: account?.weeklyBoard?.joined == true))
            }
        }
    }
}
