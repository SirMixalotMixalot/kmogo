import Foundation

/// Why a ticket can't be bought right now.
enum TicketBlock: Equatable {
    case studying, noDestination, coins(short: Int)

    var reason: String {
        switch self {
        case .studying: "Finish your run first"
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
}

extension AppStore {
    func ticketBlock(_ item: Transit) -> TicketBlock? {
        if state.activeRun != nil { return .studying }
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

    /// The cheapest ticket that gets to the city, when there's more than one to compare.
    var bestValueTicket: Transit? {
        let options = Transit.allCases.filter(reachesCity)
        return options.count > 1 ? options.min { $0.price < $1.price } : nil
    }

    /// What buying a ticket will really do on this route.
    func purchaseMessage(_ item: Transit) -> String {
        guard let leg = state.currentLeg, let km = ticketKm(item) else { return item.blurb }
        let move = reachesCity(item) ? "Takes you the remaining \(Fmt.km(km, digits: 1)) km to \(leg.to.name)"
            : "Moves you \(Fmt.km(km, digits: 1)) km closer to \(leg.to.name)"
        return "\(move) and saves \(Fmt.duration(durationFor(km: km))) of study. You’ll have \(state.coins - item.price) coins left."
    }
}
