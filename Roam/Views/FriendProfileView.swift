import SwiftUI

struct ProfileAvatar: View {
    let name: String
    var size: CGFloat = 48

    var body: some View {
        Text(String(name.trimmingCharacters(in: CharacterSet(charactersIn: "@")).prefix(1)).uppercased())
            .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
            .foregroundStyle(Theme.friend)
            .frame(width: size, height: size)
            .background(Theme.friend.opacity(0.14), in: Circle())
            .accessibilityHidden(true)
    }
}

struct UsernameEditorView: View {
    var isRequired = false
    @Environment(AppStore.self) private var store
    @Environment(AccountStore.self) private var account
    @Environment(\.dismiss) private var dismiss
    @State private var username = ""
    @State private var failure: String?
    @State private var confirmDelete = false

    private var normalized: String { RoamUsername.normalized(username) }
    private var canSave: Bool {
        RoamUsername.isValid(normalized) && normalized != account.profile?.username && !account.isBusy
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("@").foregroundStyle(.secondary)
                        TextField("Username", text: $username)
                            .textContentType(.nickname)
                            .keyboardType(.asciiCapable)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .onSubmit { if canSave { Task { await save() } } }
                    }
                } footer: {
                    Text("Use 3–20 letters, numbers, or underscores. Start with a letter or number. People can find you by this username. Changing it also changes your profile link.")
                }
                if let failure { Section { Text(failure).foregroundStyle(Theme.danger) } }
                if account.isBusy { ProgressView().frame(maxWidth: .infinity) }
                Section {
                    Button(isRequired ? "Continue" : "Save username") { Task { await save() } }
                        .buttonStyle(.primaryAction).disabled(!canSave)
                        .primaryActionRow()
                    if isRequired {
                        Button("Sign out") { Task { await account.signOut(store: store) } }
                            .disabled(account.isBusy)
                        Button("Delete account", role: .destructive) { confirmDelete = true }
                            .disabled(account.isBusy)
                    }
                } footer: {
                    Text("This is the one name people see. Your study goals are never shown to friends.")
                }
            }
            .roamPage()
            .navigationTitle("Your username")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isRequired {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(account.isBusy) }
                }
            }
            .interactiveDismissDisabled(isRequired || account.isBusy)
            .alert("Delete your account?", isPresented: $confirmDelete) {
                Button("Delete account", role: .destructive) {
                    Task { if !(await account.deleteAccount(store: store)) { failure = account.errorMessage } }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently deletes your Roam account, friends and shared progress. It can’t be undone.")
            }
            .onAppear { username = account.profile?.username ?? "" }
            .onChange(of: username) { _, _ in failure = nil }
        }
    }

    private func save() async {
        guard canSave else { return }
        if await account.setUsername(normalized, store: store) { dismiss() }
        else { failure = account.errorMessage }
    }
}

struct FriendSearchView: View {
    @Environment(AccountStore.self) private var account
    @State private var search = ""
    @State private var showAccount = false
    @State private var results: [RoamPublicProfile] = []
    @State private var loading = false
    @State private var failure: String?
    private var query: String { RoamUsername.normalized(search) }

    var body: some View {
        List {
            if account.session == nil {
                ContentUnavailableView("Sign in to find friends", systemImage: "person.crop.circle")
                Button("Sign in or create an account") { showAccount = true }
                    .buttonStyle(.primaryAction).primaryActionRow()
            } else if !RoamUsername.canSearch(query) {
                ContentUnavailableView("Find your people", systemImage: "person.2",
                    description: Text("Enter at least 2 letters of a username. You can also open a friend’s profile link."))
            } else if loading {
                ProgressView("Searching…").frame(maxWidth: .infinity)
            } else if let failure {
                ContentUnavailableView("Couldn’t search", systemImage: "wifi.exclamationmark", description: Text(failure))
                Button("Try again") { Task { await find() } }
            } else if results.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                ForEach(results) { profile in
                    NavigationLink { FriendProfileView(username: profile.username) } label: {
                        HStack(spacing: 12) {
                            ProfileAvatar(name: profile.publicName)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(profile.publicName).font(.headline)
                            }
                            Spacer()
                            if profile.relationship == .accepted {
                                Image(systemName: "person.crop.circle.badge.checkmark").foregroundStyle(Theme.success)
                                    .accessibilityLabel("Friends")
                            }
                        }
                    }
                }
            }
        }
        .roamPage()
        .navigationTitle("Find friends")
        .navigationDestination(isPresented: $showAccount) { AccountView() }
        .searchable(text: $search, prompt: "Search usernames")
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .task(id: query) { await find() }
    }

    private func find() async {
        let requestedQuery = query
        results = []
        failure = nil
        guard account.session != nil, RoamUsername.canSearch(requestedQuery) else { loading = false; return }
        loading = true
        do {
            try await Task.sleep(for: .milliseconds(300))
            let found = try await account.searchProfiles(requestedQuery)
            guard !Task.isCancelled, requestedQuery == query else { return }
            results = found
            loading = false
        } catch {
            guard !Task.isCancelled, requestedQuery == query else { return }
            Diagnostics.record(.friendSearch, error)
            failure = AccountMessages.message(for: error)
            loading = false
        }
    }
}

struct FriendProfileView: View {
    let username: String
    @Environment(AppStore.self) private var store
    @Environment(AccountStore.self) private var account
    @State private var profile: RoamPublicProfile?
    @State private var showAccount = false
    @State private var passport: FriendPassport?
    @State private var passportFailure: String?
    @State private var loadingPassport = false
    @State private var loading = true
    @State private var failure: String?
    @State private var actionFailure: String?
    @State private var confirmRemoval = false
    @State private var showUsernameEditor = false

    var body: some View {
        List {
            if account.session == nil {
                ContentUnavailableView("Meet @\(username)", systemImage: "person.crop.circle",
                    description: Text("Sign in to view this profile and add them as a friend."))
                Button("Sign in or create an account") { showAccount = true }
                    .buttonStyle(.primaryAction).primaryActionRow()
            } else if loading {
                ProgressView("Loading profile…").frame(maxWidth: .infinity)
            } else if let failure {
                ContentUnavailableView("Couldn’t load profile", systemImage: "wifi.exclamationmark", description: Text(failure))
                Button("Try again") { Task { await load() } }
            } else if let profile {
                Section {
                    VStack(spacing: 10) {
                        ProfileAvatar(name: profile.publicName, size: 80)
                        Text(profile.publicName).cardTitle()
                    }
                    .frame(maxWidth: .infinity).padding(.vertical)
                    relationshipActions(profile)
                    if let link = profile.link { ShareLink("Share profile", item: link.url) }
                }
                if profile.relationship == .accepted {
                    TitledSection("Shared journey") {
                        if let seconds = profile.studySeconds, let km = profile.virtualKm {
                            LabeledContent("Studied", value: Fmt.duration(Double(seconds)))
                            LabeledContent("Distance", value: "\(Fmt.km(km, digits: 1)) km")
                        } else {
                            Text("Progress isn’t shared yet.").foregroundStyle(.secondary)
                        }
                    }
                    TitledSection("Collected cities") {
                        if loadingPassport {
                            ProgressView("Loading collected cities…")
                        } else if let passport, passport.cityIDs != nil {
                            if passport.cities.isEmpty {
                                Text("No cities collected yet.").foregroundStyle(.secondary)
                            } else {
                                PassportCityGrid(cityIDs: passport.cityIDs ?? [], showsNames: false)
                                Text("\(passport.cities.count) cities reached")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            NavigationLink {
                                FriendPassportView(friendID: profile.id)
                            } label: { Label("View passport", systemImage: "person.crop.square.filled.and.at.rectangle") }
                        } else if let passportFailure {
                            Text(passportFailure).font(.caption).foregroundStyle(.secondary)
                            Button("Try again") { Task { await loadPassport() } }
                        } else {
                            Text("Collected cities aren’t shared yet.").foregroundStyle(.secondary)
                        }
                    }
                }
                if let actionFailure { Section { Text(actionFailure).foregroundStyle(Theme.danger) } }
                if account.isBusy { ProgressView().frame(maxWidth: .infinity) }
            } else {
                ContentUnavailableView("User not found", systemImage: "person.crop.circle.badge.questionmark",
                    description: Text("This username may have changed. Ask your friend for their latest profile link."))
            }
        }
        .roamPage()
        .navigationTitle("Profile")
        .navigationDestination(isPresented: $showAccount) { AccountView() }
        .navigationBarTitleDisplayMode(.inline)
        .task(id: account.session?.user.id) { await load() }
        .refreshable { await load() }
        .sheet(isPresented: $showUsernameEditor, onDismiss: { Task { await load() } }) { UsernameEditorView() }
        .alert("Remove this friend or request?", isPresented: $confirmRemoval) {
            Button("Cancel", role: .cancel) {}
            if let id = profile?.friendshipID {
                Button("Remove", role: .destructive) {
                    Task { await act { await account.removeFriendship(id, store: store) } }
                }
            }
        }
    }

    @ViewBuilder
    private func relationshipActions(_ profile: RoamPublicProfile) -> some View {
        switch profile.relationship {
        case .ownProfile:
            Text("This is your profile.").foregroundStyle(.secondary)
            Button("Edit username") { showUsernameEditor = true }
        case .none:
            Button {
                Task { await act { await account.requestFriend(username: profile.username, store: store) } }
            } label: { Label("Add friend", systemImage: "person.badge.plus") }
            .buttonStyle(.primaryAction).primaryActionRow()
            .disabled(account.isBusy)
        case .incoming:
            Text("Sent you a friend request").foregroundStyle(.secondary)
            if let id = profile.friendshipID {
                Button("Accept request") { Task { await act { await account.acceptFriendship(id, store: store) } } }
                    .buttonStyle(.primaryAction).primaryActionRow()
                    .disabled(account.isBusy)
                Button("Decline request", role: .destructive) { confirmRemoval = true }.disabled(account.isBusy)
            }
        case .outgoing:
            Label("Request sent", systemImage: "clock").foregroundStyle(.secondary)
            Button("Cancel request", role: .destructive) { confirmRemoval = true }.disabled(account.isBusy)
        case .accepted:
            Label("Friends", systemImage: "person.crop.circle.badge.checkmark").foregroundStyle(Theme.success)
            Button("Remove friend", role: .destructive) { confirmRemoval = true }.disabled(account.isBusy)
        }
    }

    private func load() async {
        passport = nil
        passportFailure = nil
        guard account.session != nil else { loading = false; return }
        let viewer = account.session?.user.id
        loading = true
        failure = nil
        do {
            let result = try await account.publicProfile(username: username)
            guard !Task.isCancelled, viewer == account.session?.user.id else { return }
            profile = result
            loading = false
            if result?.relationship == .accepted { await loadPassport() }
        } catch {
            guard !Task.isCancelled else { return }
            Diagnostics.record(.friendProfile, error)
            failure = AccountMessages.message(for: error)
            loading = false
        }
    }

    private func loadPassport() async {
        let viewer = account.session?.user.id
        passport = nil
        passportFailure = nil
        loadingPassport = true
        defer { loadingPassport = false }
        do {
            let result = try await account.friendPassport(username: username)
            guard !Task.isCancelled, viewer == account.session?.user.id else { return }
            passport = result
        } catch is CancellationError { return }
        catch {
            Diagnostics.record(.friendPassport, error)
            passportFailure = "Couldn’t load collected cities. Please try again."
        }
    }

    private func act(_ operation: () async -> Bool) async {
        actionFailure = nil
        if await operation() { await load() }
        else { actionFailure = account.errorMessage ?? "Couldn’t update this friend request. Try again." }
    }
}
