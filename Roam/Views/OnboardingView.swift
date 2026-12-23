import SwiftUI

struct OnboardingView: View {
    @Environment(AppStore.self) private var store
    @Environment(AccountStore.self) private var account
    @State private var name = ""
    @State private var home: City?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        RunnerDot(size: 56)
                        Text("Roam").font(.system(size: 44, weight: .heavy, design: .rounded))
                        Text("Study, and your runner travels the world. Every minute of focus moves you along a real map, from city to city.")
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
                    Text("Starting city").sectionTitle()
                } footer: {
                    Text("Your journey begins here. You can change it in Settings until your first session or ride.")
                }

                Section {
                    Button {
                        guard let home else { return }
                        store.completeOnboarding(name: "Runner", home: home, pace: 360)
                        Task { await store.chooseFirstDestination() }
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
            .roamPage()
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
                                    Image(systemName: "checkmark").foregroundStyle(Theme.accent).accessibilityHidden(true)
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
        .roamPage()
        .navigationTitle("Starting city")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// How far 30 minutes of study goes. Saved as a pace, so plus means a smaller number.
struct PacePicker: View {
    @Binding var pace: Int
    @Environment(\.dynamicTypeSize) private var typeSize
    private static let range = 240...540

    static func speed(_ pace: Int) -> Int { range.lowerBound + range.upperBound - pace }

    var body: some View {
        SafeStepper(value: Binding(get: { Self.speed(pace) }, set: { pace = Self.speed($0) }), bounds: Self.range, step: 15) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                Text("30 minutes")
                if !typeSize.isAccessibilitySize { Spacer() }
                Text("\(Fmt.km(1800 / Double(pace), digits: 1)) km").monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}

struct DestinationPicker: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State var preview: RoutePreview?
    @State private var arrived: City?
    @State private var lookup: Task<Void, Never>?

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
            List {
                Section {
                    ForEach(options) { city in
                        Button {
                            lookup = Task {
                                let found = await store.previewRoute(to: city)
                                guard !Task.isCancelled else { return }
                                lookup = nil
                                preview = found
                            }
                        } label: { row(city) }
                            .tint(.primary)
                            .disabled(store.isRouting)
                    }
                } header: {
                    Text("Rough estimates. Real routes can be much longer. Pick a city to see its real distance before you choose.")
                        .font(.footnote).textCase(nil).padding(.bottom, 4)
                }
            }
            .searchable(text: $query, prompt: "Search cities")
            .roamPage()
            .navigationTitle("Where to?")
            .navigationBarTitleDisplayMode(.inline)
            .alert("Route unavailable", isPresented: Binding(
                get: { store.routeError != nil }, set: { if !$0 { store.routeError = nil } })) {
                    Button("OK", role: .cancel) { store.routeError = nil }
                } message: { Text(store.routeError ?? "") }
            .alert(preview.map { "\($0.city.emoji) \($0.city.name)" } ?? "", isPresented: Binding(
                get: { preview != nil }, set: { if !$0 { preview = nil } }), presenting: preview) { chosen in
                    Button("Go to \(chosen.city.name)") {
                        lookup = Task {
                            await store.changeDestination(chosen.city, preview: chosen)
                            guard !Task.isCancelled else { return }
                            lookup = nil
                            guard store.routeError == nil else { return }
                            // Distance left over from an earlier run can cover the whole route.
                            if store.state.currentLeg == nil, store.state.currentCity?.id == chosen.city.id {
                                query = ""
                                arrived = chosen.city
                            } else {
                                dismiss()
                            }
                        }
                    }
                    Button("Choose another city", role: .cancel) {}
                } message: { Text($0.message(pace: store.pace)) }
            .arrivalAlert($arrived) { dismiss() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        stopLookup()
                        dismiss()
                    }
                }
            }
            .onDisappear(perform: stopLookup) // Swiping the sheet away cancels too.
            .overlay {
                if store.isRouting {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Plotting your route…").font(.headline)
                    }
                    .padding(24)
                    .background(.regularMaterial, in: .surface)
                }
            }
        }
    }

    /// Only stops what this picker started.
    private func stopLookup() {
        guard let lookup else { return }
        lookup.cancel()
        self.lookup = nil
        store.cancelRouting()
    }

    private func row(_ city: City) -> some View {
        let km = Geo.distanceKm(origin, city.coordinate) * Cities.routeFactor
        return DestinationRow(city: city, estimatedKm: km, estimatedTime: store.durationFor(km: km),
                              visited: store.state.cities.contains { $0.city.id == city.id })
    }
}

struct DestinationRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let city: City
    let estimatedKm: Double
    let estimatedTime: TimeInterval
    let visited: Bool

    var body: some View {
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Text(city.emoji).font(.title2).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(city.name).font(.headline).foregroundStyle(.primary)
                    if visited {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(Theme.success).font(.caption)
                            .accessibilityLabel("Already in your passport")
                    }
                }
                Text(city.region).font(.caption).foregroundStyle(.secondary)
            }
            if !large { Spacer(minLength: 0) }
            VStack(alignment: large ? .leading : .trailing, spacing: 2) {
                Text("About \(Fmt.roughKm(estimatedKm)) km").font(.subheadline).foregroundStyle(.primary)
                Text("about \(Fmt.roughDuration(estimatedTime)) of study").font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
