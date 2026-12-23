import Foundation

// MARK: - Places

struct City: Codable, Hashable, Identifiable, Sendable {
    let id: String
    var name: String
    let region: String
    let emoji: String
    let coordinate: Coordinate
}

enum RouteMode: String, Codable, Sendable {
    case foot, road, greatCircle

    var label: String {
        switch self {
        case .foot: "On foot"
        case .road: "Along the highway"
        case .greatCircle: "As the crow flies"
        }
    }
}

/// One stretch of the journey between two cities. The runner's position on the
/// world map is `progressKm` along `path`.
struct Leg: Codable, Hashable, Identifiable {
    var id = UUID()
    var from: City
    var to: City
    var path: [Coordinate]
    var totalKm: Double
    var progressKm: Double = 0
    var mode: RouteMode
    var startedAt: Date
    var arrivedAt: Date?

    var remainingKm: Double { max(0, totalKm - progressKm) }
    var fraction: Double { totalKm > 0 ? min(1, progressKm / totalKm) : 1 }
    var isComplete: Bool { progressKm >= totalKm - 1e-6 }
    /// Close enough to arrive, so a few metres never need their own few-second run.
    static func arrives(movedKm: Double, remainingKm: Double) -> Bool {
        movedKm > 0 && remainingKm < AppStore.arrivalToleranceKm
    }

    var track: Track { Track(path) }

    /// `path` may be thinned, so its measured length differs slightly from the real
    /// route length – map progress proportionally.
    private func trackKm(_ km: Double, _ t: Track) -> Double {
        totalKm > 0 ? km / totalKm * t.totalKm : 0
    }

    func coordinate(atProgressKm km: Double, track: Track? = nil) -> Coordinate {
        let t = track ?? self.track
        return t.coordinate(atKm: trackKm(km, t)) ?? from.coordinate
    }

    func slice(fromKm a: Double, toKm b: Double, track: Track? = nil) -> [Coordinate] {
        let t = track ?? self.track
        return t.slice(fromKm: trackKm(a, t), toKm: trackKm(b, t))
    }

    var currentCoordinate: Coordinate { coordinate(atProgressKm: progressKm) }
}

// MARK: - Runs

enum StudyGoal {
    static let characterLimit = 200

    static func normalized(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmed = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(characterLimit))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The text without its trailing line breaks when Return was just pressed, otherwise nil.
    static func submitted(_ text: String) -> String? {
        guard text.last?.isNewline == true else { return nil }
        var kept = Substring(text)
        while kept.last?.isNewline == true { kept.removeLast() }
        return String(kept.prefix(characterLimit))
    }
}

enum StudyGoalOutcome: String, Codable, CaseIterable, Identifiable {
    case done, partly, notYet

    var id: String { rawValue }
    var title: String {
        switch self {
        case .done: "Done"
        case .partly: "Partly"
        case .notYet: "Not yet"
        }
    }
}

struct RunRecord: Codable, Hashable, Identifiable {
    var crewAttendance: CrewAttendance?
    var id = UUID()
    var startDate: Date
    var endDate: Date
    var plannedKm: Double
    var distanceKm: Double
    var paceSecPerKm: Int
    var path: [Coordinate]
    var legFrom: String
    var legTo: String
    var endPlace: String?
    var completed: Bool
    var groupHost: String?
    var groupID: String?
    var distractions: Int
    var coins: Int
    var explore: Bool = false
    /// Private, optional self-reflection; independent of timer completion.
    var studyGoal: String?
    var goalOutcome: StudyGoalOutcome?
    var pomodoro: Pomodoro?
    var breaksTaken: Int?
    /// Time-warped, instantly finished and sample sessions. Missing on real runs and older saves.
    var cheated: Bool?
    /// Set when strict mode ended the run, so the summary can say why.
    var endedByStrictMode: Bool?

    var duration: TimeInterval { endDate.timeIntervalSince(startDate) }
    var isGroup: Bool { groupHost != nil }
    var routeLabel: String {
        if explore {
            if let endPlace, endPlace != legFrom { return "\(legFrom) → \(endPlace)" }
            return "Exploring \(legFrom)"
        }
        return "\(legFrom) → \(legTo)"
    }
}

enum RunKind: String, Codable {
    /// Follows the route toward your destination city.
    case journey
    /// A free run anywhere on the map; your runner ends up where it finishes.
    case explore
}

/// The run currently in progress. Persisted so a relaunch resumes it.
///
/// Times are "study time": with a cheat time-warp the run plays back faster in
/// real time, but is recorded as if the full duration was studied.
struct ActiveRun: Codable, Equatable {
    var id = UUID()
    var kind: RunKind
    var startDate: Date
    var duration: TimeInterval
    var warp: Double = 1
    var plannedKm: Double
    var paceSecPerKm: Int
    /// The path the runner follows; represents `routeKm` real kilometres (≤ plannedKm).
    var route: [Coordinate]
    var routeKm: Double
    var legID: UUID?
    var startProgressKm: Double = 0
    var group: GroupInvite?
    var studyGoal: String?
    var distractions = 0
    var backgroundedAt: Date?
    /// Set when the phone locked while Roam was in the background, which isn't leaving.
    var lockedAt: Date?
    /// Wall-clock break time. Optional fields keep existing saved runs readable.
    var pausedAt: Date?
    var pausedDuration: TimeInterval?
    /// How long the current break was meant to last. Missing means the usual five minutes.
    var breakLength: TimeInterval?
    /// Solo runs only. Blocks already followed by a break are counted in `breaksTaken`.
    var pomodoro: Pomodoro?
    var breaksTaken: Int?
    /// Set while on a break that Pomodoro scheduled, rather than one the person chose.
    var breakIsScheduled: Bool?

    static let defaultBreak: TimeInterval = 5 * 60
    /// When the current break is due to end. The run stays paused until the person resumes it,
    /// so time away is never logged as study time.
    var breakEndsAt: Date? {
        guard let end = pausedAt?.addingTimeInterval(breakLength ?? Self.defaultBreak) else { return nil }
        // A group finishes on time, whoever is on a break.
        return group.map { min(end, $0.end) } ?? end
    }
    var canExtendBreak: Bool {
        guard let end = breakEndsAt else { return false }
        return group.map { end < $0.end } ?? true
    }

    var isPaused: Bool { pausedAt != nil }
    var totalPausedDuration: TimeInterval { max(0, pausedDuration ?? 0) }
    var realEndDate: Date {
        group?.end ?? startDate.addingTimeInterval(duration / max(warp, 1) + totalPausedDuration)
    }
    /// Used by animated progress views; breaks never advance personal progress.
    var studyStartDate: Date { startDate.addingTimeInterval(totalPausedDuration) }
    var studyEndDate: Date { studyStartDate.addingTimeInterval(duration / max(warp, 1)) }

    func elapsed(at now: Date) -> TimeInterval {
        let end = min(now, group?.end ?? now)
        let creditedThrough = min(pausedAt ?? nextBreakDate ?? end, end)
        return min(duration, max(0, (creditedThrough.timeIntervalSince(startDate) - totalPausedDuration) * max(warp, 1)))
    }

    func fraction(at now: Date) -> Double { duration > 0 ? elapsed(at: now) / duration : 1 }
    func distanceKm(at now: Date) -> Double { plannedKm * fraction(at: now) }
    func remaining(at now: Date) -> TimeInterval {
        if group != nil { return max(0, realEndDate.timeIntervalSince(now)) }
        return duration - elapsed(at: now)
    }

    private func trackKm(at now: Date, _ t: Track) -> Double {
        guard routeKm > 0 else { return 0 }
        return min(distanceKm(at: now), routeKm) / routeKm * t.totalKm
    }

    func coordinate(at now: Date, track: Track) -> Coordinate {
        track.coordinate(atKm: trackKm(at: now, track)) ?? route.first ?? Coordinate(lat: 0, lon: 0)
    }

    func donePath(at now: Date, track: Track) -> [Coordinate] {
        track.slice(fromKm: 0, toKm: trackKm(at: now, track))
    }

    func aheadPath(at now: Date, track: Track) -> [Coordinate] {
        track.slice(fromKm: trackKm(at: now, track), toKm: track.totalKm)
    }

    /// Compass heading the runner is facing (looks ~60 m ahead to smooth out wiggles).
    func heading(at now: Date, track: Track) -> Double {
        let k = trackKm(at: now, track)
        guard let a = track.coordinate(atKm: max(0, k - 0.02)),
              let b = track.coordinate(atKm: min(track.totalKm, k + 0.06)), a != b else { return 0 }
        return Geo.bearing(from: a, to: b)
    }
}

// MARK: - Group runs

/// Everyone keeps their own journey and shares a finish time. New invites also
/// carry a private capability for the server-backed crew; old timer links still open.
struct GroupInvite: Codable, Hashable, Identifiable {
    var id: String
    var host: String
    var start: Date
    var km: Double
    var paceSecPerKm: Int
    var token: String?

    var isSocial: Bool { token != nil }

    var duration: TimeInterval { km * Double(paceSecPerKm) }
    var end: Date { start.addingTimeInterval(duration) }

    init(id: String = GroupInvite.makeID(), host: String, start: Date, km: Double, paceSecPerKm: Int,
         token: String? = nil) {
        self.id = id
        self.host = host
        // Whole seconds so the link round-trips exactly.
        self.start = Date(timeIntervalSince1970: start.timeIntervalSince1970.rounded())
        self.km = km
        self.paceSecPerKm = paceSecPerKm
        self.token = token
    }

    static func makeID() -> String {
        let chars = Array("abcdefghjkmnpqrstuvwxyz23456789")
        return String((0..<6).map { _ in chars.randomElement()! })
    }

    var url: URL {
        var c = URLComponents()
        c.scheme = "roam"
        c.host = "group"
        c.queryItems = [
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "host", value: host),
            URLQueryItem(name: "start", value: String(Int(start.timeIntervalSince1970))),
            URLQueryItem(name: "km", value: String(format: "%.3f", km)),
            URLQueryItem(name: "pace", value: String(paceSecPerKm)),
        ]
        if let token { c.queryItems?.append(URLQueryItem(name: "key", value: token)) }
        return c.url!
    }

    init?(url: URL) {
        guard url.scheme == "roam", url.host == "group",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else { return nil }
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard let id = value("id"), !id.isEmpty,
              let startS = value("start"), let start = TimeInterval(startS), start.isFinite,
              (0...4_102_444_800).contains(start),
              let kmS = value("km"), let km = Double(kmS), km.isFinite, km > 0, km <= 100,
              let paceS = value("pace"), let pace = Int(paceS), (60...3600).contains(pace),
              km * Double(pace) <= 43_200
        else { return nil }
        let token = value("key")
        if let token {
            guard UUID(uuidString: id) != nil, token.count == 32,
                  token.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else { return nil }
        }
        self.init(id: id, host: value("host") ?? "A friend", start: Date(timeIntervalSince1970: start),
                  km: km, paceSecPerKm: pace, token: token)
    }

    var title: String { RunPreset.name(forKm: km) }

    var shareMessage: String {
        let time = start.formatted(date: .omitted, time: .shortened)
        return "🏃 Join my \(title) study session on Roam! We start at \(time) — \(Fmt.duration(duration)) of focus. Tap to join:"
    }
}

// MARK: - Shop

enum Transit: String, CaseIterable, Codable, Identifiable {
    case bus, train, plane

    var id: String { rawValue }

    var name: String {
        switch self {
        case .bus: "Bus ticket"
        case .train: "Train ticket"
        case .plane: "Plane ticket"
        }
    }

    var symbol: String {
        switch self {
        case .bus: "bus.fill"
        case .train: "tram.fill"
        case .plane: "airplane"
        }
    }

    var price: Int {
        switch self {
        case .bus: 80
        case .train: 300
        case .plane: 900
        }
    }

    /// km skipped; nil means "the rest of the current leg".
    var km: Double? {
        switch self {
        case .bus: 15
        case .train: 60
        case .plane: nil
        }
    }

    var blurb: String {
        switch self {
        case .bus: "Hop forward 15 km along your route."
        case .train: "Skip 60 km down the line."
        case .plane: "Fly straight to your destination."
        }
    }
}

struct TransitRecord: Codable, Hashable, Identifiable {
    var id = UUID()
    var date: Date
    var kind: Transit
    var km: Double
    var legFrom: String
    var legTo: String
    var path: [Coordinate] = []
}

struct CollectedCity: Codable, Hashable, Identifiable {
    var city: City
    var date: Date
    var id: String { city.id }
}

struct Place: Codable, Hashable, Identifiable {
    var name: String
    var date: Date
    var id: String { name }
}

// MARK: - Profile & state

struct Profile: Codable, Equatable {
    var name: String
    var paceSecPerKm: Int
    var homeCityID: String
    var strictMode: Bool = false
    /// A `RunnerIcon`. Missing, or unknown to this version, means the default runner.
    var runnerIcon: String?
    /// A small square JPEG that replaces the icon. Roam never uploads it.
    var photo: Data?
}

struct GameState: Codable {
    var publicUsername: String?
    var passportRulesVersion: Int?
    var profile: Profile?
    var coins = 150
    var currentCity: City?
    var currentLeg: Leg?
    var completedLegs: [Leg] = []
    /// Distance run past the end of a leg, applied to the next one.
    var bankedKm = 0.0
    var runs: [RunRecord] = []
    var transits: [TransitRecord] = []
    var cities: [CollectedCity] = []
    var places: [Place] = []
    var activeRun: ActiveRun?
    var pendingCrewContributions: [CrewFinalContribution]?
    var pendingCrewAttendance: CrewAttendance?
    var cheats = Cheats()
}

struct Cheats: Codable, Equatable {
    var unlocked = false
    /// Real-time speed-up for solo runs (1 = off).
    var warp: Double = 1
}

// MARK: - Run presets

enum RunPreset: String, CaseIterable, Identifiable {
    case oneK, threeK, fiveK, twentyFive, fortyFive, sixty, ninety, tenK, half, marathon, custom

    /// What people choose from: study time. The distances stay for saved choices and for naming past runs.
    static let studyChoices: [RunPreset] = [.twentyFive, .fortyFive, .sixty, .ninety, .custom]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .oneK: "1K"
        case .threeK: "3K"
        case .fiveK: "5K"
        case .twentyFive: "25 min"
        case .fortyFive: "45 min"
        case .sixty: "60 min"
        case .ninety: "90 min"
        case .tenK: "10K"
        case .half: "Half"
        case .marathon: "Marathon"
        case .custom: "Custom"
        }
    }

    var km: Double? {
        switch self {
        case .oneK: 1
        case .threeK: 3
        case .fiveK: 5
        case .tenK: 10
        case .half: 21.0975
        case .marathon: 42.195
        case .twentyFive, .fortyFive, .sixty, .ninety, .custom: nil
        }
    }

    var minutes: Double? {
        switch self {
        case .twentyFive: 25
        case .fortyFive: 45
        case .sixty: 60
        case .ninety: 90
        default: nil
        }
    }

    /// Distance at someone's pace. The choices set by time, not distance, depend on it.
    func km(pace: Int, customMinutes: Double) -> Double {
        km ?? (minutes ?? customMinutes) * 60 / Double(pace)
    }

    /// Small text on the choice. When the route is shorter than the choice, it says how long the run will really be.
    func detail(pace: Int, customMinutes: Double, remainingKm: Double?) -> String {
        let full = km(pace: pace, customMinutes: customMinutes)
        let km = min(full, remainingKm ?? full)
        return minutes != nil && km == full ? "\(Fmt.km(km, digits: 1)) km" : Fmt.duration(km * Double(pace))
    }

    static func name(forKm km: Double) -> String {
        for p in allCases where p.km != nil && abs(p.km! - km) < 0.01 {
            return p == .half ? "half marathon" : (p == .marathon ? "marathon" : p.title)
        }
        return String(format: "%.1f km", km)
    }
}

// MARK: - Formatting

enum Fmt {
    /// 1:05:09 or 25:00
    static func clock(_ t: TimeInterval) -> String {
        let s = max(0, Int(t.rounded(.up)))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%02d:%02d", m, sec)
    }

    /// "4h 13m", "25 min", "45s"
    static func duration(_ t: TimeInterval) -> String {
        let s = max(0, Int(t.rounded()))
        let h = s / 3600, m = (s % 3600) / 60
        if h > 0 { return m > 0 ? "\(h)h \(m)m" : "\(h)h" }
        if m > 0 { return "\(m) min" }
        return "\(s)s"
    }

    /// The same length as `duration`, in words for VoiceOver: "1 hour, 30 minutes".
    static func spoken(_ t: TimeInterval) -> String {
        let s = max(0, Int(t.rounded()))
        let units: Set<Duration.UnitsFormatStyle.Unit> = s < 60 ? [.seconds] : [.hours, .minutes]
        return Duration.seconds(s < 60 ? s : s / 60 * 60).formatted(.units(allowed: units, width: .wide))
    }

    /// "6:00"
    static func pace(_ sec: Int) -> String { String(format: "%d:%02d", sec / 60, sec % 60) }

    static func km(_ km: Double, digits: Int = 2) -> String { String(format: "%.\(digits)f", km) }
}
