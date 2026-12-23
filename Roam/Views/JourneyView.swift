import SwiftUI
import MapKit

struct JourneyView: View {
    @Environment(AppStore.self) private var store
    @Environment(AccountStore.self) private var account
    @State private var showDestinations = false
    @State private var camera: MapCameraPosition = .automatic
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                worldMap.ignoresSafeArea(edges: .top)
                summary
            }
            .navigationTitle("Journey")
            .safeAreaInset(edge: .top) {
                HStack {
                    Text("Virtual journeys · no GPS tracking").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        let position = MapCameraPosition.region(MKCoordinateRegion(center: store.currentCoordinate.cl,
                            latitudinalMeters: 12_000, longitudinalMeters: 12_000))
                        if reduceMotion { camera = position }
                        else { withAnimation(.easeInOut(duration: 0.4)) { camera = position } }
                    } label: {
                        Label("You", systemImage: "location.fill").font(.subheadline.bold()).frame(minHeight: 44)
                    }.buttonStyle(.borderedProminent).accessibilityLabel("Find my virtual position")
                }.padding(.horizontal).background(.regularMaterial)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .sheet(isPresented: $showDestinations) { DestinationPicker() }
            .onChange(of: store.state.currentLeg?.id) { _, _ in camera = .automatic }
        }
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
                    .stroke(.purple.opacity(0.8), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [6, 6]))
            }
            if let leg = store.state.currentLeg {
                let track = leg.track
                MapPolyline(coordinates: leg.path.clCoordinates)
                    .stroke(.gray, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [2, 6]))
                MapPolyline(coordinates: leg.slice(fromKm: 0, toKm: leg.progressKm, track: track).clCoordinates)
                    .stroke(Theme.orange, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                Marker(leg.to.name, systemImage: "flag.checkered", coordinate: leg.to.coordinate.cl).tint(.gray)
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
                    Marker("\(friend.publicName) · virtual", systemImage: "person.fill", coordinate: coordinate.cl)
                        .tint(.blue)
                }
            }
        }
        .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
        .id(store.state.currentLeg?.id) // re-fit the camera when the leg changes
    }

    private var summary: some View {
        FitOrScroll { summaryContent }
            .padding()
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
            .padding()
            // Large text scrolls here instead of hiding the whole map.
            .frame(maxHeight: typeSize.isAccessibilitySize ? 420 : .infinity, alignment: .bottom)
    }

    private var summaryContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            StatTiles {
                StatTile(label: "Run", value: Fmt.km(store.totalKm, digits: 1), unit: "km")
                StatTile(label: "Studied", value: Fmt.duration(store.totalStudyTime))
                StatTile(label: "Cities", value: "\(store.state.cities.count)")
            }
            Divider()
            if let leg = store.state.currentLeg {
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                layout {
                    Text("Heading to \(leg.to.emoji) \(leg.to.name)").font(.headline)
                    if !typeSize.isAccessibilitySize { Spacer() }
                    Button("Change") { showDestinations = true }.font(.subheadline)
                }
                LegProgressBar(fraction: leg.fraction)
                Text("\(Fmt.km(leg.remainingKm, digits: 1)) km to go · \(leg.mode.label)")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let city = store.state.currentCity {
                Text("Resting in \(city.emoji) \(city.name)").font(.headline)
                Button("Choose your next stop") { showDestinations = true }.buttonStyle(.primaryAction)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
