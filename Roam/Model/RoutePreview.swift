import Foundation

/// A real route to a city, looked up so its distance can be shown before the journey changes.
struct RoutePreview {
    let city: City
    let start: Coordinate
    let route: RouteResult
    /// Distance already run that will count toward this route.
    let bankedKm: Double

    var creditKm: Double { min(bankedKm, route.km) }
    var kmToGo: Double { route.km - creditKm }

    func message(pace: Int) -> String {
        let distance = "The real route is \(Fmt.km(route.km, digits: 1)) km."
        if Leg.arrives(movedKm: creditKm, remainingKm: kmToGo) { return "\(distance) You’ve already run far enough to get there." }
        let time = "about \(Fmt.duration(kmToGo * Double(pace))) of study at your pace"
        if creditKm < 0.05 { return "The real route is \(Fmt.km(route.km, digits: 1)) km, \(time)." }
        return "\(distance) You’ve already run \(Fmt.km(creditKm, digits: 1)) km of it, so that leaves \(time)."
    }
}

extension AppStore {
    /// "131.2 km to go · about 13h 7m of study · On foot"
    func toGo(_ leg: Leg) -> String {
        "\(Fmt.km(leg.remainingKm, digits: 1)) km to go · about \(Fmt.duration(durationFor(km: leg.remainingKm))) of study · \(leg.mode.label)"
    }
}

extension Fmt {
    /// Rounded so a straight-line estimate doesn't read like a measured distance.
    static func roughKm(_ km: Double) -> Int {
        let step = km < 10 ? 1.0 : km < 100 ? 5 : km < 1_000 ? 10 : 50
        return max(1, Int((km / step).rounded() * step))
    }

    /// "25 min", "2h 30m", "13h"
    static func roughDuration(_ t: TimeInterval) -> String {
        let step: TimeInterval = t < 3_600 ? 300 : t < 5 * 3_600 ? 1_800 : 3_600
        return duration(max(300, (t / step).rounded() * step))
    }
}
