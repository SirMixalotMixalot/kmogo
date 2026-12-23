import SwiftUI
import MapKit

struct FriendsView: View {
    var onOpenJourney: (() -> Void)? = nil
    @Environment(AppStore.self) private var store
    @Environment(AccountStore.self) private var account
    @State private var showUsernameEditor = false
    @State private var showAccount = false
    @State private var selectedFriend: RoamFriend?
    @State private var confirmRemoval = false

    private var requests: [RoamFriend] { account.friends.filter { $0.status != .accepted } }
    private var accepted: [RoamFriend] { account.friends.filter { $0.status == .accepted } }

    var body: some View {
        NavigationStack {
            List {
                if account.session == nil {
                    Section {
                        ContentUnavailableView("Study with friends", systemImage: "person.2",
                            description: Text("See each other on the map, compare your weeks and study together."))
                    }
                    Section {
                        Button("Sign in or create an account") { showAccount = true }
                            .buttonStyle(.primaryAction).primaryActionRow()
                    }
                } else {
                    if account.profile != nil, account.profile?.username == nil {
                        Section {
                            Text("Choose a username so friends can find you.").foregroundStyle(.secondary)
                            Button("Choose a username") { showUsernameEditor = true }
                                .buttonStyle(.primaryAction).primaryActionRow()
                        }
                    }
                    if !requests.isEmpty {
                        Section {
                            ForEach(requests) { friend in friendRow(friend) }
                        } header: { Text("Requests").sectionTitle() }
                    }
                    if account.weeklyBoardProblem != .unavailable {
                        Section {
                            NavigationLink { WeeklyBoardView() } label: { WeeklyBoardRow(board: account.weeklyBoard) }
                        }
                    }
                    Section {
                        if accepted.isEmpty {
                            Text("Search a username or open a profile link to add your first friend.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(accepted) { friend in friendRow(friend) }
                        NavigationLink { FriendSearchView() } label: { RowLabel("Find friends", systemImage: "magnifyingglass") }
                        if let onOpenJourney, accepted.contains(where: { $0.coordinate != nil }) {
                            Button(action: onOpenJourney) { RowLabel("See friends on the map", systemImage: "map.fill") }
                        }
                    } header: { Text("Friends").sectionTitle() }
                    AccountFeedback()
                }
            }
            .roamPage()
            .navigationTitle("Friends")
            .navigationDestination(isPresented: $showAccount) { AccountView() }
            .refreshable { await refresh() }
            .task { await refresh() }
            .sheet(isPresented: $showUsernameEditor) { UsernameEditorView() }
            .alert("Remove this friend or request?", isPresented: $confirmRemoval) {
                Button("Cancel", role: .cancel) {}
                if let friend = selectedFriend {
                    Button("Remove \(friend.publicName)", role: .destructive) {
                        Task { await account.remove(friend, store: store) }
                    }
                }
            }
        }
    }

    private func refresh() async {
        await account.refresh(store: store)
        await account.refreshWeeklyBoard(store: store, reload: true)
    }

    private func friendRow(_ friend: RoamFriend) -> some View {
        HStack {
            if let username = friend.username {
                NavigationLink { FriendProfileView(username: username) } label: { friendDetails(friend) }
            } else if friend.status == .accepted {
                NavigationLink { FriendPassportView(friendID: friend.friendID) } label: { friendDetails(friend) }
            } else {
                friendDetails(friend)
            }
            Spacer()
            if friend.status == .incoming {
                Button("Accept") { Task { await account.accept(friend, store: store) } }
                    .buttonStyle(.smallAction)
            }
            Menu {
                Button("Remove", role: .destructive) {
                    selectedFriend = friend
                    confirmRemoval = true
                }
            } label: {
                Label("Friend options", systemImage: "ellipsis")
                    .labelStyle(.iconOnly).frame(width: 44, height: 44)
            }
        }
        .disabled(account.isBusy)
    }

    private func friendDetails(_ friend: RoamFriend) -> some View {
        HStack(spacing: 12) {
            ProfileAvatar(name: friend.publicName, size: 38)
            VStack(alignment: .leading, spacing: 4) {
                Text(friend.publicName).font(.headline)
                switch friend.status {
                case .incoming:
                    Text("Wants to add you").font(.caption).foregroundStyle(.secondary)
                case .outgoing:
                    Text("Request sent").font(.caption).foregroundStyle(.secondary)
                case .accepted:
                    if let seconds = friend.studySeconds, let km = friend.virtualKm {
                        Text("\(Fmt.duration(Double(seconds))) studied · \(Fmt.km(km, digits: 1)) km")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("Progress isn’t shared yet").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
