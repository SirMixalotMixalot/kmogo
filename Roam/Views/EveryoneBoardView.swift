import SwiftUI

/// The Everyone half of the weekly board. `WeeklyBoardView` owns the list and both confirmations.
struct EveryoneBoardSections: View {
    let askToJoin: () -> Void
    let askToReport: (WeeklyBoard.Entry) -> Void
    @Environment(AppStore.self) private var store
    @Environment(AccountStore.self) private var account
    @State private var showUsernameEditor = false

    var body: some View {
        // Above the ranking, because fifty rows would push it out of sight.
        AccountFeedback()
        if let board = account.everyoneBoard {
            if board.joined { standings(board) } else { invitation }
        } else if account.everyoneProblem == .failed {
            ContentUnavailableView {
                Label("Couldn’t load Everyone", systemImage: "wifi.exclamationmark")
            } description: {
                Text("Check your connection and try again.")
            } actions: {
                Button("Try again") { Task { await account.refreshEveryoneBoard(store: store) } }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
        }
    }

    // MARK: Joining

    @ViewBuilder private var invitation: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text("See how your week compares with everyone in Roam who joins.").cardTitle()
                Text("You aren’t on this board. It’s a separate choice from the friends board.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
        }
        Section {
            if let profile = account.profile, profile.username == nil {
                Button("Choose a username") { showUsernameEditor = true }
                    .buttonStyle(.primaryAction).primaryActionRow()
                    .sheet(isPresented: $showUsernameEditor) { UsernameEditorView() }
            } else {
                Button("Join Everyone", action: askToJoin)
                    .buttonStyle(.primaryAction).primaryActionRow()
                    .disabled(account.isBusy || account.profile == nil)
            }
        } footer: {
            Text(account.profile?.username == nil ? "You need a username to join Everyone."
                 : "You’ll see what is shared before anything is sent.")
        }
    }

    // MARK: Standings

    @ViewBuilder private func standings(_ board: WeeklyBoard) -> some View {
        let myID = account.session?.user.id
        // The server sends the top 50 and then this person if they aren't among them.
        let apart = board.entries.last.flatMap { $0.id == myID && ($0.rank == nil || board.entries.count > 50) ? $0 : nil }
        let ranked = board.entries.filter { $0.id != apart?.id }
        if let apart {
            Section {
                WeeklyBoardEntryRow(entry: apart, isYou: true)
            } footer: {
                if let reason = apart.missingRankReason { Text(reason) }
            }
        }
        Section {
            ForEach(ranked) { entry in
                if entry.id == myID {
                    WeeklyBoardEntryRow(entry: entry, isYou: true)
                } else {
                    WeeklyBoardEntryRow(entry: entry, isYou: false)
                        .contextMenu {
                            Button("Hide and report", systemImage: "hand.raised", role: .destructive) { askToReport(entry) }
                                .disabled(account.isBusy)
                        }
                        .accessibilityAction(named: "Hide and report") { if !account.isBusy { askToReport(entry) } }
                }
            }
            if ranked.allSatisfy({ $0.id == myID }) {
                Text("Nobody else is ranked this week yet.").foregroundStyle(.secondary)
            }
        } header: {
            Text(board.period).sectionTitle()
        } footer: {
            Text("The top 50 by study time. Times are reported by each person’s phone. Touch and hold someone to hide and report them. \(board.resetNote)")
        }
        if account.everyoneProblem == .failed {
            Section { Text("Couldn’t update just now. Pull down to try again.").foregroundStyle(.secondary) }
        }
        Section {
            Button("Leave Everyone", role: .destructive) {
                Task { await account.setEveryoneBoard(joined: false, store: store) }
            }
            .disabled(account.isBusy)
        } footer: {
            Text("People stop seeing you the next time their board loads. You stay on the friends board.")
        }
    }
}

extension WeeklyBoard {
    /// What someone agrees to by joining Everyone.
    static func everyoneTerms(username: String, onFriendsBoard: Bool) -> String {
        let terms = "Anyone in Roam who joins can see @\(username) and your study time this week. "
            + "Your sessions, goals and map position stay private."
        return onFriendsBoard ? terms : terms + " You’ll join the friends board too."
    }
}

extension WeeklyBoard.Entry {
    /// Why this person has no rank of their own on Everyone. Nil when they have one.
    var missingRankReason: String? {
        guard rank == nil else { return nil }
        return studyMinutes == 0
            ? "No rank yet. You’ll get one when a study run of a minute or more ends this week."
            : "Your time is hidden from Everyone because it’s more than 16 hours a day this week. You’ll get a rank if it drops back under that as the week goes on."
    }
}
