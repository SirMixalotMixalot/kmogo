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
        .roamPage()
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
        } catch {
            Diagnostics.record(.friendPassport, error)
            failure = "Check your connection and try again."
        }
    }
}

struct FriendPassportContent: View {
    let passport: FriendPassport

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 12) {
                ProfileAvatar(name: passport.publicName, size: 60)
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(passport.publicName)’s passport").cardTitle()
                }
            }
            HStack {
                StatTile(label: "Cities collected", value: "\(passport.cities.count)", unit: "/ \(Cities.all.count)")
                if let seconds = passport.studySeconds { StatTile(label: "Logged study time", value: Fmt.duration(Double(seconds))) }
                if let km = passport.virtualKm { StatTile(label: "Distance", value: Fmt.km(km, digits: 1), unit: "km") }
            }
            Text("Cities reached").font(.headline)
            PassportAreas(cityIDs: passport.cityIDs ?? [])
            Text("Study-session history and private goals aren’t shared in a friend’s passport.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Every city badge, grouped by area with a count of how many are collected.
struct PassportAreas: View {
    let cityIDs: [String]

    var body: some View {
        let collected = Set(cityIDs)
        VStack(alignment: .leading, spacing: 22) {
            ForEach(CityArea.populated) { area in
                let got = area.cities.filter { collected.contains($0.id) }.count
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(area.rawValue).font(.subheadline.bold())
                        Spacer()
                        if got == area.cities.count {
                            Image(systemName: "checkmark.seal.fill").foregroundStyle(Theme.success)
                        }
                        Text("\(got)/\(area.cities.count)").font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(area.rawValue), \(got) of \(area.cities.count) collected")
                    .accessibilityAddTraits(.isHeader)
                    PassportCityGrid(cityIDs: cityIDs, locked: area.cities)
                }
            }
        }
    }
}

struct PassportCityGrid: View {
    let cityIDs: [String]
    /// Show all of these, with a lock on the ones not collected. Otherwise show only collected cities.
    var locked: [City]?
    var showsNames = true
    @Environment(\.dynamicTypeSize) private var typeSize
    private var cities: [City] { locked ?? PassportCities.resolve(cityIDs) }
    private var columns: Int { !showsNames ? 6 : typeSize.isAccessibilitySize ? 2 : 4 }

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
                                if showsNames { Text(city.name).font(.caption).lineLimit(2).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true) }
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
