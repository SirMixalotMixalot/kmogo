import SwiftUI

struct ShopView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @State var confirm: Transit?
    @State var receipt: RideReceipt?
    @State private var showDestinations = false
    @State private var arrived: City?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Earn coins by running: 10 per km, plus a 20% bonus when you finish a run without bailing.")
                        Text("Spend them on tickets to cover ground faster.")
                    }
                    .font(.subheadline).foregroundStyle(.secondary)
                }

                Section("Tickets") {
                    if store.ticketBlock(.bus) == .noDestination {
                        Button { showDestinations = true } label: {
                            Label(TicketBlock.noDestination.reason, systemImage: "flag.checkered").bold()
                        }
                        .accessibilityHint("Tickets move you along the way to a city")
                    }
                    ForEach(Transit.allCases) { item in
                        ticketRow(item)
                    }
                }

                if !store.state.transits.isEmpty {
                    Section("Recent rides") {
                        ForEach(store.state.transits.prefix(10)) { ride in
                            HStack {
                                Image(systemName: ride.kind.symbol).frame(width: 28)
                                VStack(alignment: .leading) {
                                    Text("\(Fmt.km(ride.km, digits: 1)) km by \(ride.kind.rawValue)")
                                    Text("\(ride.legFrom) → \(ride.legTo)").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(ride.date.formatted(date: .abbreviated, time: .omitted))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Shop")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { CoinBadge(coins: store.state.coins) } }
            .alert(receipt?.title ?? "", isPresented: Binding(get: { receipt != nil }, set: { if !$0 { receipt = nil } }),
                   presenting: receipt) { _ in
                Button("OK") {}
            } message: { Text($0.message) }
            .sheet(isPresented: $showDestinations) { DestinationPicker() }
            .alert(confirm.map { "Buy a \($0.name.lowercased())?" } ?? "",
                   isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                   presenting: confirm) { item in
                Button("Buy for \(item.price) coins") {
                    let bought = store.buy(item)
                    if let city = store.arrivedCity {
                        arrived = city
                        store.arrivedCity = nil
                    } else {
                        receipt = bought
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { item in
                Text(store.purchaseMessage(item))
            }
            .alert(arrived.map { "\($0.emoji) Welcome to \($0.name)!" } ?? "",
                   isPresented: Binding(get: { arrived != nil }, set: { if !$0 { arrived = nil } })) {
                Button("Nice") {}
            } message: {
                Text("You've added a new city to your passport. Pick your next destination from the Run tab.")
            }
        }
    }

    private func ticketRow(_ item: Transit) -> some View {
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 14))
        let block = store.ticketBlock(item)
        return layout {
            Image(systemName: item.symbol)
                .font(.title2)
                .foregroundStyle(.white)
                .frame(minWidth: 48, minHeight: 48)
                .background(Theme.orange.gradient, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                if store.bestValueTicket == item {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { bestValueTitle(item) }
                        VStack(alignment: .leading, spacing: 4) { bestValueTitle(item) }
                    }
                } else {
                    Text(item.name).font(.headline)
                }
                Text(item.blurb).font(.caption).foregroundStyle(.secondary)
                if let leg = store.state.currentLeg, let km = store.ticketKm(item) {
                    Text("Saves \(Fmt.duration(store.durationFor(km: km))) on the way to \(leg.to.name)")
                        .font(.caption2).foregroundStyle(Theme.orange)
                }
                // A missing destination blocks every ticket, so that's explained once above them.
                if let block, block != .noDestination {
                    Text(block.reason).font(.caption.bold())
                }
            }
            if !large { Spacer(minLength: 0) }
            Button {
                confirm = item
            } label: {
                Text(large ? "\(item.price) coins" : "\(item.price)").monospacedDigit()
            }
            .buttonStyle(.borderedProminent)
            .disabled(block != nil)
            .accessibilityLabel("Buy \(item.name.lowercased()), \(item.price) coins")
            .accessibilityHint(block?.reason ?? "")
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func bestValueTitle(_ item: Transit) -> some View {
        Text(item.name).font(.headline)
        Text("Best value").font(.caption2.bold()).foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Theme.action, in: Capsule())
            .accessibilityLabel("Best value, the cheapest ticket that reaches your city")
    }
}
