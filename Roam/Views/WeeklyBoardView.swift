import SwiftUI

/// The way in from Friends.
struct WeeklyBoardRow: View {
    let board: WeeklyBoard?
    @Environment(AccountStore.self) private var account

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text("Weekly board").font(.headline)
                Text(status).font(.subheadline).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: "trophy.fill").foregroundStyle(Theme.accent)
        }
    }

    private var status: String {
        guard let board else { return "Compare your week with friends or everyone." }
        guard board.joined else { return "Compare your week with friends or everyone. Off until you join." }
        guard let entry = board.entries.first(where: { $0.id == account.session?.user.id }), let rank = entry.rank else {
            return "No time on the board yet."
        }
        return "You’re #\(rank) this week with \(entry.studyTime)."
    }
}

struct WeeklyBoardView: View {
    enum Scope: String { case friends = "Friends", everyone = "Everyone" }

    @Environment(AppStore.self) private var store
    @Environment(AccountStore.self) private var account
    @State private var scope: Scope
    @State private var confirmJoin = false
    @State private var reporting: WeeklyBoard.Entry?

    init(scope: Scope = .friends) { _scope = State(initialValue: scope) }

    private var hasFriends: Bool { account.friends.contains { $0.status == .accepted } }

    var body: some View {
        List {
            if account.session == nil {
                ContentUnavailableView("Sign in to compare weeks", systemImage: "person.2")
            } else if account.weeklyBoardProblem == .unavailable {
                ContentUnavailableView("Not available yet", systemImage: "list.number",
                    description: Text("The weekly board isn’t ready. Check back later. Your friends and study time aren’t affected."))
            } else if account.everyoneProblem == .unavailable {
                // The server isn't ready for Everyone. The friends board carries on without it.
                if scope == .everyone {
                    Section { Text("Everyone isn’t available yet. Here’s your friends board.").foregroundStyle(.secondary) }
                }
                friendsBoard
            } else {
                Section {
                    Picker("Board", selection: $scope) {
                        ForEach([Scope.friends, .everyone], id: \.self) { Text($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                switch scope {
                case .friends: friendsBoard
                case .everyone: EveryoneBoardSections(askToJoin: { confirmJoin = true }, askToReport: { reporting = $0 })
                }
            }
            if !showsEveryone { AccountFeedback() }
        }
        .roamPage()
        .navigationTitle("Weekly board")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await reload()
            // Also asks again after an earlier "not available yet".
            if scope == .everyone || account.everyoneProblem == .unavailable { await account.refreshEveryoneBoard(store: store) }
        }
        .task { await reload() }
        .task(id: EveryoneLoad(scope: scope, userID: account.session?.user.id)) {
            if scope == .everyone { await account.refreshEveryoneBoard(store: store) }
        }
        .onChange(of: account.session?.user.id) {
            // A question asked of one person must not be answered by another.
            confirmJoin = false
            reporting = nil
        }
        .alert("Join Everyone?", isPresented: $confirmJoin) {
            Button("Cancel", role: .cancel) {}
            Button("Join Everyone") { Task { await account.setEveryoneBoard(joined: true, store: store) } }
        } message: {
            if let username = account.profile?.username {
                Text(WeeklyBoard.everyoneTerms(username: username, onFriendsBoard: account.weeklyBoard?.joined == true))
            }
        }
        .alert("Hide and report?", isPresented: Binding(
            get: { reporting != nil }, set: { if !$0 { reporting = nil } }), presenting: reporting) { entry in
            Button("Cancel", role: .cancel) {}
            Button("Hide and report", role: .destructive) { Task { await account.hideAndReport(entry, store: store) } }
        } message: { entry in
            Text("You and \(entry.publicName) won’t see each other on Everyone, and Roam will get your report. Friendships don’t change. You can’t undo this in the app.")
        }
    }

    private struct EveryoneLoad: Equatable {
        let scope: Scope
        let userID: UUID?
    }

    private var showsEveryone: Bool {
        account.session != nil && account.weeklyBoardProblem != .unavailable
            && account.everyoneProblem != .unavailable && scope == .everyone
    }

    @ViewBuilder private var friendsBoard: some View {
        if let board = account.weeklyBoard {
            if board.joined { standings(board) } else { invitation }
        } else if account.weeklyBoardProblem == .failed {
            ContentUnavailableView {
                Label("Couldn’t load the board", systemImage: "wifi.exclamationmark")
            } description: {
                Text("Check your connection and try again.")
            } actions: {
                Button("Try again") { Task { await reload() } }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
        }
    }

    private func reload() async { await account.refreshWeeklyBoard(store: store, reload: true) }

    private func setJoined(_ joined: Bool) {
        Task { await account.setWeeklyBoard(joined: joined, store: store) }
    }

    // MARK: Joining

    @ViewBuilder private var invitation: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                Text("See how your week of studying compares with friends.").cardTitle()
                Label("Ranked by logged study time only. Distance doesn’t count.", systemImage: "clock")
                Label("Starts again every Monday at 00:00 UTC.", systemImage: "arrow.counterclockwise")
                Label("Only accepted friends who also joined can see you. Leave whenever you like.", systemImage: "person.2")
            }
            .font(.subheadline)
            .padding(.vertical, 6)
        }
        sharingNote
        Section {
            Button("Join the weekly board") { setJoined(true) }
                .buttonStyle(.primaryAction).primaryActionRow()
                .disabled(account.isBusy)
        } footer: {
            Text("Joining sends your total study time for this week to Roam. Your sessions and goals stay private.")
        }
    }

    // MARK: Standings

    @ViewBuilder private func standings(_ board: WeeklyBoard) -> some View {
        Section {
            ForEach(board.entries) { entry in
                WeeklyBoardEntryRow(entry: entry, isYou: entry.id == account.session?.user.id)
            }
        } header: {
            Text(board.period).sectionTitle()
        } footer: {
            Text(board.resetNote)
        }
        if !hasFriends {
            Section {
                Text("Add a friend to compare your weeks.").foregroundStyle(.secondary)
                NavigationLink { FriendSearchView() } label: { RowLabel("Find friends", systemImage: "magnifyingglass") }
            }
        } else if board.entries.count == 1 {
            Section {
                Text("No friends on the board yet. They’ll appear here once they join and share their progress.")
                    .foregroundStyle(.secondary)
            }
        } else if board.entries.allSatisfy({ $0.rank == nil }) {
            Section {
                Text("Nobody has logged study time this week yet. The first study run takes the lead.")
                    .foregroundStyle(.secondary)
            }
        }
        sharingNote
        if account.weeklyBoardProblem == .failed {
            Section { Text("Couldn’t update just now. Pull down to try again.").foregroundStyle(.secondary) }
        }
        Section {
            Button("Leave the weekly board", role: .destructive) { setJoined(false) }
                .disabled(account.isBusy)
        } footer: {
            Text("Ranked by logged study time, as reported by each person’s phone. Your time updates when a study run ends. Once you leave, friends stop seeing you the next time their board loads. Leaving also takes you off Everyone. You can rejoin at any time.")
        }
    }

    @ViewBuilder private var sharingNote: some View {
        if account.profile?.shareProgress == false {
            Section {
                Label("Friends can’t see you on the board while “Share progress with accepted friends” is off. You can turn it on in Friends.",
                      systemImage: "eye.slash")
                    .font(.subheadline)
            }
        }
    }
}

struct WeeklyBoardEntryRow: View {
    let entry: WeeklyBoard.Entry
    let isYou: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            HStack(spacing: 12) {
                Text(entry.rank.map(String.init) ?? "–")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(entry.rank == 1 ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
                    .frame(minWidth: 24)
                if isYou { RunnerDot(size: 38) } else { ProfileAvatar(name: entry.publicName, size: 38) }
                Text(entry.publicName).font(.headline).lineLimit(1).truncationMode(.middle)
                if isYou { Text("You").font(.caption).foregroundStyle(.secondary) }
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }
            Text(entry.studyTime)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(entry.rank == nil ? .secondary : .primary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([entry.rank.map { "Rank \($0)" } ?? "Not ranked yet",
                             isYou ? "You" : entry.publicName, entry.studyTime].joined(separator: ", "))
    }
}

extension WeeklyBoard.Entry {
    /// Whole minutes, the same precision the ranking uses.
    var studyTime: String { studyMinutes > 0 ? Fmt.duration(Double(studyMinutes) * 60) : "No time yet" }
}

extension WeeklyBoard {
    /// "Mon, Dec 21 – Sun, Dec 27 (UTC)"
    var period: String {
        var day = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
        day.timeZone = .gmt
        return "\(weekStartsAt.formatted(day)) – \(resetsAt.addingTimeInterval(-1).formatted(day)) (UTC)"
    }

    var resetNote: String {
        let local = resetsAt.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().hour().minute())
        return "Resets Monday at 00:00 UTC. That’s \(local) for you."
    }
}
