import SwiftUI

struct OnboardingView: View {
    @Environment(AppStore.self) private var store
    @Environment(AccountStore.self) private var account
    @State private var name = ""
    @State private var home: City?
    @State private var pace = 360

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        RunnerDot(size: 56)
                        Text("Roam").font(.system(size: 44, weight: .heavy, design: .rounded))
                        Text("Study to run across the world. Every focus session is a run on a real map — a 30 minute session is a 5K. Keep studying and watch yourself travel from city to city.")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }
                .listRowBackground(Color.clear)

                Section {
                    NavigationLink {
                        StartCityPicker(selected: home) { home = $0 }
                    } label: {
                        if let home {
                            LabeledContent("\(home.emoji) \(home.name)", value: home.region)
                        } else {
                            Text("Choose your starting city")
                        }
                    }
                } header: {
                    Text("Starting city")
                } footer: {
                    Text("Your journey begins here. You can change it in Settings until your first run or ride.")
                }

                Section {
                    PacePicker(pace: $pace)
                } header: {
                    Text("Your pace")
                } footer: {
                    Text("At \(Fmt.pace(pace)) /km, a 5K is a \(Fmt.duration(5 * Double(pace))) study session.")
                }

                Section {
                    Button {
                        guard let home else { return }
                        store.completeOnboarding(name: "Runner", home: home, pace: pace)
                        Task { await Notifier.requestAuthorization() }
                    } label: {
                        Text("Start roaming")
                    }
                    .buttonStyle(.primaryAction)
                    .disabled(home == nil)
                    .primaryActionRow()
                } footer: {
                    if home == nil { Text("Choose a starting city to begin.") }
                }
            }
        }
    }
}

/// Every city, searchable and grouped by area.
struct StartCityPicker: View {
    @Environment(\.dismiss) private var dismiss
    var selected: City?
    let onSelect: (City) -> Void
    @State private var query = ""

    static func groups(matching query: String) -> [(area: CityArea, cities: [City])] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return CityArea.populated.compactMap { area in
            let cities = area.cities.filter {
                term.isEmpty || $0.name.localizedStandardContains(term) || $0.region.localizedStandardContains(term)
            }
            return cities.isEmpty ? nil : (area, cities)
        }
    }

    var body: some View {
        let groups = Self.groups(matching: query)
        List {
            ForEach(groups, id: \.area) { group in
                Section(group.area.rawValue) {
                    ForEach(group.cities) { city in
                        Button {
                            onSelect(city)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Text(city.emoji).font(.title2).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(city.name).font(.headline).foregroundStyle(.primary)
                                    Text(city.region).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if city.id == selected?.id {
                                    Image(systemName: "checkmark").foregroundStyle(Theme.orange).accessibilityHidden(true)
                                }
                            }
                        }
                        .tint(.primary) // Plain list text; the orange tint fades the region too much to read.
                        .accessibilityAddTraits(city.id == selected?.id ? .isSelected : [])
                    }
                }
            }
        }
        .overlay { if groups.isEmpty { ContentUnavailableView.search(text: query) } }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search cities")
        .navigationTitle("Starting city")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct PacePicker: View {
    @Binding var pace: Int

    var body: some View {
        Stepper(value: $pace, in: 240...540, step: 15) {
            HStack {
                Text("Pace")
                Spacer()
                Text("\(Fmt.pace(pace)) /km").monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}

struct DestinationPicker: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var origin: Coordinate { store.currentCoordinate }

    private var options: [City] {
        // Mid-route you can head back to where you started; at rest, not to where you already are.
        let exclude = store.state.currentLeg.map { $0.to.id } ?? store.state.currentCity?.id
        return Cities.all
            .filter { $0.id != exclude }
            .filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.region.localizedCaseInsensitiveContains(query) }
            .sorted { Geo.distanceKm(origin, $0.coordinate) < Geo.distanceKm(origin, $1.coordinate) }
    }

    var body: some View {
        NavigationStack {
            List(options) { city in
                Button {
                    Task {
                        await store.changeDestination(city)
                        if store.routeError == nil { dismiss() }
                    }
                } label: {
                    row(city)
                }
                .tint(.primary)
                .disabled(store.isRouting)
            }
            .searchable(text: $query, prompt: "Search cities")
            .navigationTitle("Where to?")
            .navigationBarTitleDisplayMode(.inline)
            .alert("Route unavailable", isPresented: Binding(
                get: { store.routeError != nil }, set: { if !$0 { store.routeError = nil } })) {
                    Button("OK", role: .cancel) { store.routeError = nil }
                } message: { Text(store.routeError ?? "") }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .overlay {
                if store.isRouting {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Plotting your route…").font(.headline)
                    }
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
        }
    }

    private func row(_ city: City) -> some View {
        let km = Geo.distanceKm(origin, city.coordinate) * Cities.routeFactor
        let visited = store.state.cities.contains { $0.city.id == city.id }
        return HStack(spacing: 12) {
            Text(city.emoji).font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(city.name).font(.headline).foregroundStyle(.primary)
                    if visited { Image(systemName: "checkmark.seal.fill").foregroundStyle(.green).font(.caption) }
                }
                Text(city.region).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("~\(Int(km)) km").font(.subheadline.monospacedDigit()).foregroundStyle(.primary)
                Text("~\(Fmt.duration(store.durationFor(km: km))) of study").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
