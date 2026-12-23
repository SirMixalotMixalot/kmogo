import Foundation

/// A friendly guess at what's left of the trip, in the kind of sessions this person usually does.
enum JourneyForecast {
    /// The middle length of the last five sessions, to the nearest five minutes. Very short tries and cheat runs don't count.
    static func usualSession(_ runs: [RunRecord]) -> TimeInterval? {
        let recent = runs.filter { $0.cheated != true }.sorted { $0.startDate > $1.startDate }.map(\.duration).filter { $0 >= 5 * 60 }.prefix(5).sorted()
        guard !recent.isEmpty else { return nil }
        return max(5, (recent[recent.count / 2] / 300).rounded() * 5) * 60
    }

    /// "60 km to Hamilton, about 6 more 1h sessions", or nil without a destination.
    static func line(remainingKm: Double, to city: String?, pace: Int, runs: [RunRecord]) -> String? {
        guard let city, remainingKm.isFinite, remainingKm > 0, pace > 0 else { return nil }
        let distance = "\(Fmt.km(remainingKm, digits: remainingKm < 10 ? 1 : 0)) km to \(city)"
        let time = remainingKm * Double(pace)
        if let session = usualSession(runs), time > session {
            let count = Int((time / session).rounded(.up))
            // Past this, a session count is only discouraging.
            if count <= 30 { return "\(distance), about \(count) more \(Fmt.duration(session).replacingOccurrences(of: " min", with: "-min")) sessions" }
        }
        let rounded = time < 600 ? max(60, time) : time < 36_000 ? (time / 300).rounded() * 300 : (time / 3600).rounded() * 3600
        return "\(distance), about \(Fmt.duration(rounded)) of study"
    }
}
