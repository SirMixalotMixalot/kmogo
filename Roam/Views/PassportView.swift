import SwiftUI

struct PassportView: View {
    @Environment(AppStore.self) private var store
    @Environment(AccountStore.self) private var account
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selected: RunRecord?
    @State private var showSettings = false
    @State private var showAccount = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    profileHeader
                    if account.session != nil {
                        NavigationLink { AccountView() } label: { Label("Account", systemImage: "person.crop.circle") }
                    }
                }
                if account.session == nil {
                    Section {
                        Button("Sign in or create an account") { showAccount = true }
                            .buttonStyle(.primaryAction).primaryActionRow()
                    }
                }

                Section("Study sessions") {
                    if !store.state.runs.isEmpty {
                        StatTiles {
                            ForEach(StudyPeriod.allCases) { period in
                                StatTile(label: period.current,
                                         value: StudyTotals.text(StudyTotals.current(store.state.runs, period: period, now: store.clock())))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .accessibilityElement(children: .combine)
                            }
                        }
                    }
                    NavigationLink { StudySessionsView() } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(Self.historyTitle(count: store.state.runs.count), systemImage: "clock.arrow.circlepath")
                                .font(.headline)
                            Text("Study time by day, week and month, and PNG recaps").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(store.state.runs.sorted { $0.startDate > $1.startDate }.prefix(3)) { run in
                        Button { selected = run } label: { StudySessionRow(run: run) }.foregroundStyle(.primary)
                    }
                }

                Section("Cities collected · \(store.state.cities.count)/\(Cities.all.count)") {
                    PassportAreas(cityIDs: store.state.cities.map(\.city.id)).padding(.vertical, 6)
                }

                if !store.state.places.isEmpty {
                    Section("Places passed through") {
                        ForEach(store.state.places.reversed()) { place in
                            HStack {
                                Label(place.name, systemImage: "mappin.circle.fill")
                                Spacer()
                                Text(place.date.formatted(date: .abbreviated, time: .omitted))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }

            }
            .navigationTitle("Passport")
            .navigationDestination(isPresented: $showAccount) { AccountView() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                }
            }
            .sheet(item: $selected) { run in
                RunSummaryView(record: store.run(id: run.id) ?? run, isNew: false) { selected = nil }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
        }
    }

    static func historyTitle(count: Int) -> String {
        count == 0 ? "Your study sessions" : count == 1 ? "View your session" : "View all \(count) sessions"
    }

    private var profileHeader: some View {
        VStack(alignment: .leading, spacing: 14) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                      : AnyLayout(HStackLayout(spacing: 12))
            layout {
                RunnerDot(size: 48)
                VStack(alignment: .leading) {
                    Text(store.state.profile?.name ?? "Runner").font(.title2.bold())
                    Text("Pace \(Fmt.pace(store.pace)) /km").font(.subheadline).foregroundStyle(.secondary)
                }
                if !typeSize.isAccessibilitySize { Spacer() }
                CoinBadge(coins: store.state.coins)
            }
            StatTiles {
                StatTile(label: "Total", value: Fmt.km(store.totalKm, digits: 1), unit: "km")
                StatTile(label: "Studied", value: Fmt.duration(store.totalStudyTime))
                StatTile(label: "Longest", value: store.longestRun.map { Fmt.duration($0.duration) } ?? "—")
            }
        }
        .padding(.vertical, 6)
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
                        Text("Add a week of sample runs")
                        if addingRuns { Spacer(); ProgressView() }
                    }
                }
                .disabled(addingRuns || store.state.activeRun != nil)
                Button("Disable cheats", role: .destructive) { store.state.cheats = Cheats() }
            } header: {
                Text("Cheats 🕹️")
            } footer: {
                Text("Time warp speeds up new solo runs (a 5K takes 30 s at 60×) but records the full study time. During a run, a Finish button completes it instantly.")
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
                if codeRejected { Text("Nice try. That's not it.").foregroundStyle(.red) }
            }
        }
    }

    static func resetMessage(onWeeklyBoard: Bool) -> String {
        let message = "Your runs, cities, and coins will be erased."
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
                Section {
                    TextField("Private nickname (this device only)", text: Binding(
                        get: { store.state.profile?.name ?? "" },
                        set: { v in store.updateProfile { $0.name = v } }))
                    PacePicker(pace: Binding(
                        get: { store.pace },
                        set: { v in store.updateProfile { $0.paceSecPerKm = v } }))
                } header: {
                    Text("Profile")
                } footer: {
                    Text("Pace turns study time into distance. At \(Fmt.pace(store.pace)) /km, 30 minutes of study moves you \(Fmt.km(1800 / Double(store.pace), digits: 1)) km. A slower pace makes each trip take more study time.")
                }
                Section {
                    NavigationLink { RunnerAvatarPicker() } label: {
                        HStack {
                            Text("Your runner")
                            Spacer()
                            RunnerDot(size: 32).accessibilityHidden(true)
                        }
                    }
                }
                if store.canChangeStartCity, let start = store.state.currentCity {
                    Section {
                        NavigationLink {
                            StartCityPicker(selected: start) { store.changeStartCity(to: $0) }
                        } label: {
                            LabeledContent("Starting city", value: "\(start.emoji) \(start.name)")
                        }
                    } footer: {
                        Text("You can change this until your first run or ride. A route you’ve already planned will be cleared.")
                    }
                }
                Section {
                    Toggle("Strict mode", isOn: Binding(
                        get: { store.state.profile?.strictMode ?? false },
                        set: { v in store.updateProfile { $0.strictMode = v } }))
                } footer: {
                    Text("Strict mode ends a run when Roam sees you’ve left for more than a minute. Locking your phone is usually fine if it asks for a passcode right away, but Roam can’t always tell locking from leaving.")
                }
                Section("App blocking") { AppBlockingView() }
                Section {
                    Toggle("Animate running avatar", isOn: $avatarMotion)
                } header: {
                    Text("Motion")
                } footer: {
                    Text(reduceMotion ? "iOS Reduce Motion is on, so your avatar stays still. Your timer and journey progress normally." : "Your avatar stays still during runs so it doesn’t distract you. Turn this on if you’d like it to bob and tilt.")
                }
                Section {
                    Toggle("Haptic feedback", isOn: $haptics)
                } footer: {
                    Text("Small taps when you start, pause, pass a kilometre or finish a run, when a break ends, and when you set a destination or take a ride.")
                }
                if store.cheatsAllowed { cheatSection }
                Section {
                    Button("Reset all progress", role: .destructive) { confirmReset = true }
                }
            }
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
