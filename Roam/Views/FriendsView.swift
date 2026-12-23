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
                            description: Text("Find friends by username and share your virtual journey."))
                    }
                    Section {
                        Button("Sign in or create an account") { showAccount = true }
                            .buttonStyle(.primaryAction).primaryActionRow()
                    }
                } else {
                    if let profile = account.profile {
                        Section {
                            HStack(spacing: 12) {
                                ProfileAvatar(name: profile.publicName)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(profile.publicName).font(.headline)
                                    if profile.username == nil {
                                        Text("Choose a username so friends can find you.")
                                            .font(.subheadline).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            if profile.username == nil {
                                Button("Choose a username") { showUsernameEditor = true }
                                    .buttonStyle(.primaryAction).listRowSeparator(.hidden)
                            } else {
                                Button("Edit username") { showUsernameEditor = true }
                            }
                            if let username = profile.username, let link = ProfileLink(username: username) {
                                ShareLink("Share your profile", item: link.url)
                            }
                            NavigationLink {
                                FriendSearchView()
                            } label: {
                                Label("Find friends", systemImage: "magnifyingglass")
                            }
                        } header: {
                            Text("Your profile")
                        }
                        Section {
                            Toggle("Share progress with accepted friends", isOn: Binding(
                                get: { account.profile?.shareProgress ?? false },
                                set: { enabled in Task { await account.setSharing(enabled, store: store) } }
                            ))
                            .disabled(account.isBusy)
                        } header: {
                            Text("Progress sharing")
                        } footer: {
                            Text("Shares your virtual map position, study time, virtual distance and collected-city passport with accepted friends. Your session history and study goals stay private. Updates while Roam is open.")
                        }
                    }
                    if account.weeklyBoardProblem != .unavailable {
                        Section {
                            NavigationLink { WeeklyBoardView() } label: { WeeklyBoardRow(board: account.weeklyBoard) }
                        }
                    }
                    if let onOpenJourney {
                        Section {
                            Button(action: onOpenJourney) {
                                Label("See everyone on Journey", systemImage: "map")
                            }
                        } footer: {
                            Text("Your virtual position and your friends’ shared positions are together on the Journey map.")
                        }
                    }
                    if !requests.isEmpty {
                        Section("Requests") {
                            ForEach(requests) { friend in friendRow(friend) }
                        }
                    }
                    Section("Friends") {
                        if accepted.isEmpty {
                            Text("Search a username or open a profile link to add your first friend.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(accepted) { friend in friendRow(friend) }
                    }
                    AccountFeedback()
                }
            }
            .navigationTitle("Friends")
            .navigationDestination(isPresented: $showAccount) { AccountView() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { AccountView() } label: {
                        Label("Account", systemImage: "person.crop.circle")
                    }
                }
            }
            .refreshable { await refresh() }
            .task { await refresh() }
            .sheet(isPresented: $showUsernameEditor) { UsernameEditorView() }
            .confirmationDialog("Remove this friend or request?", isPresented: $confirmRemoval,
                                titleVisibility: .visible) {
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
                    .buttonStyle(.bordered)
            }
            Menu {
                Button("Remove", role: .destructive) {
                    selectedFriend = friend
                    confirmRemoval = true
                }
            } label: {
                Label("Friend options", systemImage: "ellipsis")
                    .labelStyle(.iconOnly).padding(8)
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
                        Text("\(Fmt.duration(Double(seconds))) studied · \(Fmt.km(km, digits: 1)) virtual km")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("Progress isn’t shared yet").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
