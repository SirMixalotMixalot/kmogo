import SwiftUI

struct FriendPassportView: View {
    var username: String?
    var friendID: UUID?
    @Environment(AccountStore.self) private var account
    @State private var passport: FriendPassport?
    @State private var loading = true
    @State private var failure: String?

    var body: some View {
        ScrollView {
            Group {
                if loading {
                    ProgressView("Opening passport…")
                } else if let failure {
                    ContentUnavailableView("Couldn’t open passport", systemImage: "wifi.exclamationmark", description: Text(failure))
                    Button("Try again") { Task { await load() } }
                } else if let passport, passport.cityIDs != nil {
                    FriendPassportContent(passport: passport)
                } else {
                    ContentUnavailableView("Passport isn’t shared", systemImage: "lock",
                        description: Text("Passports are visible to accepted friends who share their journey. Collected cities appear after your friend shares them from Roam."))
                }
            }.padding().frame(maxWidth: .infinity)
        }
        .navigationTitle("Passport")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: account.session?.user.id) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        passport = nil
        failure = nil
        guard let viewer = account.session?.user.id else { loading = false; return }
        loading = true
        defer { loading = false }
        do {
            let found: FriendPassport?
            if let friendID { found = try await account.friendPassport(userID: friendID) }
            else if let username { found = try await account.friendPassport(username: username) }
            else { found = nil }
            guard !Task.isCancelled, viewer == account.session?.user.id else { return }
            passport = found
        } catch is CancellationError {
            return
        } catch { failure = "Check your connection and try again." }
    }
}

struct FriendPassportContent: View {
    let passport: FriendPassport

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 12) {
                ProfileAvatar(name: passport.displayName, size: 60)
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(passport.displayName)’s passport").font(.title2.bold())
                    if let username = passport.username { Text("@\(username)").foregroundStyle(.secondary) }
                }
            }
            HStack {
                StatTile(label: "Cities collected", value: "\(passport.cities.count)", unit: "/ \(Cities.all.count)")
                if let seconds = passport.studySeconds { StatTile(label: "Logged study time", value: Fmt.duration(Double(seconds))) }
                if let km = passport.virtualKm { StatTile(label: "Virtual distance", value: Fmt.km(km, digits: 1), unit: "km") }
            }
            Text("Cities reached on their virtual journey").font(.headline)
            PassportCityGrid(cityIDs: passport.cityIDs ?? [], showsLocked: true)
            Text("Study-session history and private goals aren’t shared in a friend’s passport.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct PassportCityGrid: View {
    let cityIDs: [String]
    var showsLocked = false
    var showsNames = true
    private var cities: [City] { showsLocked ? Cities.all : PassportCities.resolve(cityIDs) }
    private var columns: Int { showsNames ? 4 : 6 }

    var body: some View {
        let collected = Set(cityIDs)
        VStack(spacing: 14) {
            ForEach(0..<((cities.count + columns - 1) / columns), id: \.self) { row in
                HStack(alignment: .top, spacing: 6) {
                    ForEach(0..<columns, id: \.self) { column in
                        let index = row * columns + column
                        if index < cities.count {
                            let city = cities[index]
                            let got = collected.contains(city.id)
                            VStack(spacing: 4) {
                                Text(got ? city.emoji : "🔒").font(.title).opacity(got ? 1 : 0.3)
                                if showsNames { Text(city.name).font(.caption2).lineLimit(2).multilineTextAlignment(.center) }
                            }
                            .frame(maxWidth: .infinity)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(city.name), \(got ? "collected" : "not collected")")
                        } else {
                            Color.clear.frame(maxWidth: .infinity).frame(height: 1).accessibilityHidden(true)
                        }
                    }
                }
            }
        }
    }
}
