import SwiftUI

/// The arrival banner in a run's summary, with the way to the next city.
struct ArrivalCard: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    let city: City
    @State private var showDestinations = false

    var body: some View {
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 14))
        VStack(alignment: .leading, spacing: 12) {
            layout {
                Text(city.emoji).font(.system(size: 40)).accessibilityHidden(true)
                VStack(alignment: .leading) {
                    Text(store.arrivalVisit.title(city)).font(.headline)
                    Text(store.arrivalVisit.passportNote).font(.subheadline).foregroundStyle(.secondary)
                }
                if !large { Spacer(minLength: 0) }
            }
            .accessibilityElement(children: .combine)
            if let leg = store.state.currentLeg {
                // Passing a city on the way somewhere else needs no new choice.
                if leg.from.id == city.id {
                    Label("Next stop: \(leg.to.name), \(Fmt.km(leg.remainingKm, digits: 1)) km", systemImage: "flag.checkered")
                        .font(.subheadline.bold())
                }
            } else {
                Button { showDestinations = true } label: {
                    Label("Choose next city", systemImage: "flag.checkered").frame(maxWidth: .infinity, minHeight: 32)
                }.buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Theme.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 16))
        .background(.background, in: RoundedRectangle(cornerRadius: 16))
        .sheet(isPresented: $showDestinations) { DestinationPicker() }
    }
}

/// The same news after a ticket ride, or when distance already run covers a whole new route.
private struct ArrivalAlert: ViewModifier {
    @Environment(AppStore.self) private var store
    @Binding var city: City?
    var message: String?
    /// Set by the destination picker, which is already the place to choose the next city.
    var closePicker: (() -> Void)?
    @State private var showDestinations = false

    func body(content: Content) -> some View {
        content
            .alert(city.map { "\($0.emoji) \(store.arrivalVisit.title($0))" } ?? "",
                   isPresented: Binding(get: { city != nil }, set: { if !$0 { city = nil } })) {
                Button("Choose next city") { if closePicker == nil { showDestinations = true } }
                Button("Not now", role: .cancel) { closePicker?() }
            } message: { Text(message ?? store.arrivalVisit.passportNote) }
            .background { Color.clear.sheet(isPresented: $showDestinations) { DestinationPicker() } }
    }
}

extension View {
    func arrivalAlert(_ city: Binding<City?>, message: String? = nil, closePicker: (() -> Void)? = nil) -> some View {
        modifier(ArrivalAlert(city: city, message: message, closePicker: closePicker))
    }
}
