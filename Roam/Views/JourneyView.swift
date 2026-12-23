import SwiftUI
import MapKit

struct JourneyView: View {
    @Environment(AppStore.self) private var store
    @Environment(AccountStore.self) private var account
    @State private var showDestinations = false
    @State private var showShop = false
    @State private var showCities = false
    @State private var camera: MapCameraPosition = .automatic
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        worldMap
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(alignment: .trailing, spacing: 12) {
                    Button(action: findMe) { Label("Show where I am", systemImage: "location.fill") }
                        .buttonStyle(.mapControl)
                    summary
                }
                .padding(.horizontal, 12).padding(.bottom, 12)
            }
            .sheet(isPresented: $showDestinations) { DestinationPicker() }
            .sheet(isPresented: $showShop) { ShopView() }
            .sheet(isPresented: $showCities) { CitiesView() }
            .onChange(of: store.state.currentLeg?.id) { _, _ in camera = .automatic }
    }

    private func findMe() {
        let position = MapCameraPosition.region(MKCoordinateRegion(center: store.currentCoordinate.cl,
            latitudinalMeters: 12_000, longitudinalMeters: 12_000))
        if reduceMotion { camera = position }
        else { withAnimation(.easeInOut(duration: 0.4)) { camera = position } }
    }

    private var worldMap: some View {
        Map(position: $camera, interactionModes: .all) {
            // Everywhere you've actually been: runs (solid) and ticket rides (dashed).
            ForEach(store.state.runs) { run in
                MapPolyline(coordinates: run.path.clCoordinates)
                    .stroke(Theme.orange.opacity(0.9), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            }
            ForEach(store.state.transits) { ride in
                MapPolyline(coordinates: ride.path.clCoordinates)
                    .stroke(Theme.orange.opacity(0.6), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [6, 6]))
            }
            if let leg = store.state.currentLeg {
                let track = leg.track
                MapPolyline(coordinates: leg.path.clCoordinates)
                    .stroke(Theme.ahead, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [2, 6]))
                MapPolyline(coordinates: leg.slice(fromKm: 0, toKm: leg.progressKm, track: track).clCoordinates)
                    .stroke(Theme.orange, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                Marker(leg.to.name, systemImage: "flag.checkered", coordinate: leg.to.coordinate.cl).tint(Theme.ahead)
            }
            ForEach(store.state.cities) { collected in
                Annotation(collected.city.name, coordinate: collected.city.coordinate.cl) {
                    Text(collected.city.emoji)
                        .font(.title3)
                        .padding(5)
                        .background(.white, in: Circle())
                        .overlay(Circle().stroke(Theme.orange, lineWidth: 2))
                }
            }
            Annotation("You", coordinate: store.currentCoordinate.cl) { RunnerDot(size: 30) }
            ForEach(account.friends) { friend in
                if let coordinate = friend.coordinate {
                    Marker(friend.publicName, systemImage: "person.fill", coordinate: coordinate.cl)
                        .tint(Theme.friendPin)
                }
            }
        }
        .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
        .id(store.state.currentLeg?.id) // re-fit the camera when the leg changes
    }

    private var summary: some View {
        FitOrScroll { summaryContent }
            // Large text scrolls here instead of hiding the whole map.
            .frame(maxHeight: typeSize.isAccessibilitySize ? 420 : nil)
            .fixedSize(horizontal: false, vertical: !typeSize.isAccessibilitySize)
            .mapPanel()
    }

    private var summaryContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let leg = store.state.currentLeg {
                let title = Text("\(leg.to.emoji) \(leg.to.name)").cardTitle().accessibilityLabel("Heading to \(leg.to.name)")
                let change = Button("Change city") { showDestinations = true }.buttonStyle(.smallAction).lineLimit(1)
                ViewThatFits(in: .horizontal) {
                    HStack { title; Spacer(); change }
                    VStack(alignment: .leading, spacing: 8) { title; change }
                }
                LegProgressBar(fraction: leg.fraction)
                Text(store.toGo(leg)).font(.subheadline).foregroundStyle(.secondary)
            } else if let city = store.state.currentCity {
                Text("Resting in \(city.emoji) \(city.name)").cardTitle()
                Button("Choose your next city") { showDestinations = true }.buttonStyle(.primaryAction)
            }
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Button { showShop = true } label: { Label("Tickets", systemImage: "ticket.fill") }
                    .accessibilityHint("Spend coins to travel faster")
                Button { showCities = true } label: {
                    Label("\(store.state.cities.count) \(store.state.cities.count == 1 ? "city" : "cities")", systemImage: "checkmark.seal.fill")
                }
                .accessibilityHint("Opens your passport")
            }
            .buttonStyle(.secondaryAction)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Every city collected so far, and the places passed on the way.
struct CitiesView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    PassportAreas(cityIDs: store.state.cities.map(\.city.id)).padding(.vertical, 6)
                } header: { Text("Cities collected · \(store.state.cities.count) of \(Cities.all.count)").sectionTitle() }
                if !store.state.places.isEmpty {
                    Section {
                        ForEach(store.state.places.reversed()) { place in
                            HStack {
                                Label(place.name, systemImage: "mappin.circle.fill")
                                Spacer()
                                Text(place.date.formatted(date: .abbreviated, time: .omitted))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } header: { Text("Places passed through").sectionTitle() }
                }
            }
            .roamPage()
            .navigationTitle("Passport")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
