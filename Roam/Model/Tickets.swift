import Foundation

/// Why a ticket can't be bought right now.
enum TicketBlock: Equatable {
    case studying, routing, noDestination, coins(short: Int)

    var reason: String {
        switch self {
        case .studying: "Finish your run first"
        case .routing: "Wait for your new route"
        case .noDestination: "Choose a destination first"
        case .coins(let short): "Need \(short) more \(short == 1 ? "coin" : "coins")"
        }
    }
}

/// What a ticket did, for the message shown right after buying it.
struct RideReceipt {
    let ride: TransitRecord
    let newCities: [City]
    let remainingKm: Double
    let coinsLeft: Int

    var title: String { "\(ride.kind.rawValue.capitalized) ride done" }
    var message: String {
        let moved = "You’re \(Fmt.km(ride.km, digits: 1)) km closer to \(ride.legTo), with \(Fmt.km(remainingKm, digits: 1)) km to go."
        let stamps = newCities.isEmpty ? "" : " New in your passport: \(newCities.map(\.name).formatted())."
        return "\(moved)\(stamps) You have \(coinsLeft) coins left."
    }

    /// For a ride that arrived: what it means for the passport, with any other cities it added.
    func arrivalMessage(_ visit: CityVisit) -> String {
        let others = newCities.filter { $0.name != ride.legTo }
        return others.isEmpty ? visit.passportNote
            : "\(visit.passportNote) Also new on the way: \(others.map(\.name).formatted())."
    }
}

extension AppStore {
    func ticketBlock(_ item: Transit) -> TicketBlock? {
        if state.activeRun != nil { return .studying }
        // A ride taken now would be lost when the new route replaces this one.
        if isRouting { return .routing }
        guard let leg = state.currentLeg, !leg.isComplete else { return .noDestination }
        return state.coins < item.price ? .coins(short: item.price - state.coins) : nil
    }

    /// How far a ticket moves the runner on this route, never past the city.
    func ticketKm(_ item: Transit) -> Double? {
        state.currentLeg.map { min(item.km ?? $0.remainingKm, $0.remainingKm) }
    }

    private func reachesCity(_ item: Transit) -> Bool {
        guard let leg = state.currentLeg, let km = ticketKm(item) else { return false }
        return leg.remainingKm - km < Self.arrivalToleranceKm
    }

    /// The cheapest way to the city, when several tickets get there. Nothing is marked when
    /// repeating cheaper tickets would arrive for the same coins or fewer.
    var bestValueTicket: Transit? {
        let options = Transit.allCases.filter(reachesCity)
        guard options.count > 1, let best = options.min(by: { $0.price < $1.price }),
              let km = state.currentLeg?.remainingKm else { return nil }
        let cheaper = Transit.allCases.filter { $0.price < best.price }
        return Self.canArrive(km, with: cheaper, coins: best.price) ? nil : best
    }

    /// Whether any mix of these tickets, repeated as needed, covers the distance within the coins.
    private static func canArrive(_ km: Double, with tickets: [Transit], coins: Int) -> Bool {
        km < arrivalToleranceKm || tickets.contains {
            $0.price <= coins && canArrive(km - ($0.km ?? km), with: tickets, coins: coins - $0.price)
        }
    }

    /// What buying a ticket will really do on this route.
    func purchaseMessage(_ item: Transit) -> String {
        guard let leg = state.currentLeg, let km = ticketKm(item) else { return item.blurb }
        let move = reachesCity(item) ? "Takes you the remaining \(Fmt.km(km, digits: 1)) km to \(leg.to.name)"
            : "Moves you \(Fmt.km(km, digits: 1)) km closer to \(leg.to.name)"
        return "\(move) and saves \(Fmt.duration(durationFor(km: km))) of study. You’ll have \(state.coins - item.price) coins left."
    }
}
