import Foundation
import Observation
import UIKit

/// Single source of truth for the game. All rules (distance credit, coins, arrivals,
/// explore runs, strict mode, transit, cheats) live here so they can be unit tested.
@MainActor
@Observable
final class AppStore {
    var state: GameState {
        didSet { save() }
    }

    /// Group run waiting to start (host created it, or opened from an invite link).
    var lobbyInvite: GroupInvite?
    /// Run to show the summary / share card for, right after finishing.
    var finishedRunID: UUID?
    /// Transient final content for the matching Live Activity; not journey data.
    private(set) var runActivityCompletion: RunActivityCompletion?
    /// City reached during the last run or ticket ride.
    var arrivedCity: City?
    /// What reaching `arrivedCity` means, so each announcement says what really happened.
    private(set) var arrivalVisit = CityVisit.new
    var appBlocker: AppBlocker?
    var isRouting = false
    var routeError: String?
    var isStartingGroup = false
    /// Shared between solo setup and the group lobby; never included in invite links.
    var studyGoalDraft = ""
    var goalPromptRunID: UUID?
    /// Public identity only; a private on-device nickname must never enter an invite.
    var publicUsername: String? {
        get { state.publicUsername }
        set {
            if state.publicUsername != newValue { state.publicUsername = newValue }
        }
    }
    var publicName: String { publicUsername.map { "@\($0)" } ?? "Roam user" }

    static let strictGrace: TimeInterval = 60
    static let coinsPerKm = 10.0
    static let arrivalToleranceKm = 0.05
    static let cheatCode = "ROAMFAST"

    /// Cheats only exist in Xcode and TestFlight builds (see `BuildChannel`). Release builds
    /// start locked and unlock once the launch check confirms a TestFlight install.
    #if DEBUG
    var cheatsAllowed = true
    #else
    var cheatsAllowed = false
    #endif
    var cheatsActive: Bool { cheatsAllowed && state.cheats.unlocked }

    private(set) var accountID: UUID?
    @ObservationIgnored private let guestFileURL: URL?
    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private var journeyVersion = UUID()
    /// The route lookup in progress. Its answer is ignored once this changes.
    @ObservationIgnored private var routingRequest: UUID?
    @ObservationIgnored var routeProvider: (Coordinate, Coordinate) async -> RouteResult
    @ObservationIgnored var placeNamer: (Coordinate) async -> String?
    @ObservationIgnored var notificationsEnabled: Bool
    @ObservationIgnored var clock: () -> Date = Date.init
    /// Follow-up work after a run (naming places, re-routing). Tests await it.
    @ObservationIgnored var pendingWork: Task<Void, Never>?

    nonisolated static var defaultURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("roam-state-v2.json")
    }

    init(fileURL: URL? = AppStore.defaultURL,
         routeProvider: @escaping (Coordinate, Coordinate) async -> RouteResult = RouteService.route,
         placeNamer: @escaping (Coordinate) async -> String? = PlaceNamer.locality,
         notificationsEnabled: Bool = true) {
        self.fileURL = fileURL
        self.guestFileURL = fileURL
        self.routeProvider = routeProvider
        self.placeNamer = placeNamer
        self.notificationsEnabled = notificationsEnabled
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(GameState.self, from: data) {
            state = decoded
        } else {
            if let fileURL, FileManager.default.fileExists(atPath: fileURL.path) { Diagnostics.record(.openJourney, .unreadableData) }
            state = GameState()
        }
        reconcilePassport()
    }

    private func save() {
        guard let fileURL else { return }
        do {
            try JSONEncoder().encode(state).write(to: fileURL, options: .atomic)
        } catch {
            Diagnostics.record(.saveJourney, error)
        }
    }

    /// Removes a deleted account's journey cache from this device. Call after switching away from it.
    func removeAccountCache(for id: UUID) {
        guard accountID != id, let url = accountFileURL(for: id) else { return }
        try? FileManager.default.removeItem(at: url)
        TimeLapseLibrary.beside(url).removeAll(for: id)
    }

    private func accountFileURL(for id: UUID) -> URL? {
        guestFileURL?.deletingLastPathComponent()
            .appendingPathComponent("roam-account-\(id.uuidString.lowercased()).json")
    }

    /// Keep each signed-in account's journey separate from the guest journey.
    /// Importing the guest journey is an explicit choice on the sign-in screen.
    func useAccount(_ id: UUID?, importGuestProgress: Bool = false) throws {
        guard accountID != id else { return }
        let destination = id.flatMap(accountFileURL(for:)) ?? guestFileURL

        let nextState: GameState
        var importedGuest: UUID?
        if let destination, FileManager.default.fileExists(atPath: destination.path) {
            nextState = try JSONDecoder().decode(GameState.self, from: Data(contentsOf: destination))
        } else if id != nil && accountID == nil && importGuestProgress {
            nextState = state
            importedGuest = id
        } else {
            nextState = GameState()
        }

        // Check that the new account's cache can be saved before leaving the current journey.
        if let destination {
            try JSONEncoder().encode(nextState).write(to: destination, options: .atomic)
        }
        if let importedGuest, let guestFileURL { TimeLapseLibrary.beside(guestFileURL).move(from: nil, to: importedGuest) }
        pendingWork?.cancel()
        pendingWork = nil
        if notificationsEnabled { Notifier.cancel(Notifier.runIDs) }
        accountID = id
        journeyVersion = UUID()
        fileURL = destination
        state = nextState
        reconcilePassport()
        lobbyInvite = nil
        finishedRunID = nil
        runActivityCompletion = nil
        arrivedCity = nil
        cancelRouting()
        routeError = nil
        isStartingGroup = false
        studyGoalDraft = ""
        goalPromptRunID = nil
        if let run = state.activeRun { begin(run) }
        appDidBecomeActive()
    }

    // MARK: - Derived stats

    var pace: Int { state.profile?.paceSecPerKm ?? 360 }
    var totalKm: Double { state.runs.reduce(0) { $0 + $1.distanceKm } }
    var totalStudyTime: TimeInterval { state.runs.reduce(0) { $0 + $1.duration } }
    func progressSnapshot(userID: UUID, at now: Date) -> ProgressSnapshot {
        let run = state.activeRun
        let sampledAt = run?.backgroundedAt ?? now
        let elapsed = run?.elapsed(at: sampledAt) ?? 0
        let distance = run?.distanceKm(at: sampledAt) ?? 0
        let coordinate = run.map { $0.coordinate(at: sampledAt, track: Track($0.route)) } ?? currentCoordinate
        return ProgressSnapshot(
            userID: userID,
            studySeconds: Int64(max(0, totalStudyTime + elapsed).rounded(.down)),
            virtualKm: totalKm + distance,
            virtualLatitude: coordinate.lat,
            virtualLongitude: coordinate.lon,
            collectedCityIDs: PassportCities.resolve(state.cities.map { $0.city.id }).map(\.id)
        )
    }
    var longestRun: RunRecord? { state.runs.max { $0.duration < $1.duration } }
    var warp: Double { cheatsActive ? max(1, state.cheats.warp) : 1 }

    /// The runner's current spot on the world map.
    var currentCoordinate: Coordinate {
        state.currentLeg?.currentCoordinate ?? state.currentCity?.coordinate ?? Cities.waterloo.coordinate
    }

    func run(id: UUID) -> RunRecord? { state.runs.first { $0.id == id } }

    func durationFor(km: Double) -> TimeInterval { km * Double(pace) }

    // MARK: - Onboarding & settings

    func completeOnboarding(name: String, home: City, pace: Int) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        state.profile = Profile(name: trimmed.isEmpty ? "Runner" : trimmed, paceSecPerKm: pace, homeCityID: home.id)
        state.currentCity = home
        collect(home)
    }

    /// The one name shown for this person anywhere: their username, or "Guest" without an account.
    var shownName: String { accountID == nil ? "Guest" : publicName }

    /// Heads a new runner toward the closest city, so the first session is one tap away.
    /// Without a connection nothing is chosen, and the Study screen asks instead.
    func chooseFirstDestination() async {
        guard state.currentLeg == nil, state.runs.isEmpty, let home = state.currentCity else { return }
        let nearest = Cities.all.filter { $0.id != home.id }
            .min { Geo.distanceKm(home.coordinate, $0.coordinate) < Geo.distanceKm(home.coordinate, $1.coordinate) }
        guard let nearest else { return }
        await setDestination(nearest)
        if state.currentLeg == nil { routeError = nil }
    }

    /// The start stays changeable until the first session or ride makes it part of the journey.
    var canChangeStartCity: Bool {
        state.profile != nil && state.activeRun == nil && state.runs.isEmpty && state.transits.isEmpty
            && state.completedLegs.isEmpty && (state.currentLeg?.progressKm ?? 0) == 0
            && !isRouting && !isStartingGroup
    }

    /// Moves an unused start. A route planned from the old city no longer applies.
    func changeStartCity(to city: City) {
        guard canChangeStartCity, city.id != state.currentCity?.id else { return }
        state.profile?.homeCityID = city.id
        state.currentLeg = nil
        state.currentCity = city
        state.cities = []
        collect(city)
    }

    func resetProgress() {
        appBlocker?.stop()
        journeyVersion = UUID()
        pendingWork?.cancel()
        pendingWork = nil
        cancelRouting()
        isStartingGroup = false
        studyGoalDraft = ""
        if notificationsEnabled { Notifier.cancel(Notifier.runIDs) }
        state = GameState()
        lobbyInvite = nil
        finishedRunID = nil
        runActivityCompletion = nil
        arrivedCity = nil
    }

    func updateProfile(_ change: (inout Profile) -> Void) {
        guard var p = state.profile else { return }
        change(&p)
        state.profile = p
    }

    // MARK: - Journey

    /// Where a route to the next destination starts. An unsupported old route restarts from its last city.
    private var routeStart: Coordinate? {
        guard let leg = state.currentLeg else { return state.currentCity?.coordinate }
        return leg.mode == .greatCircle ? leg.from.coordinate : leg.currentCoordinate
    }

    private func startRouting() -> UUID {
        let request = UUID()
        routingRequest = request
        routeError = nil
        isRouting = true
        return request
    }

    /// Stops waiting for a route at once. A late answer or failure then changes nothing.
    func cancelRouting() {
        routingRequest = nil
        isRouting = false
    }

    /// Looks up the real route to a city without changing the journey.
    func previewRoute(to city: City) async -> RoutePreview? {
        guard !isRouting, state.activeRun == nil, let start = routeStart else { return nil }
        let request = startRouting()
        defer { if routingRequest == request { cancelRouting() } }
        let route = await routeProvider(start, city.coordinate)
        guard routingRequest == request, !Task.isCancelled, routeStart == start else { return nil }
        guard route.isUsable else {
            routeError = "We couldn’t find a road to \(city.name). Check your connection or choose another city. Your current journey is unchanged."
            return nil
        }
        let recovered = state.currentLeg.map { $0.mode == .greatCircle ? $0.progressKm : 0 } ?? 0
        return RoutePreview(city: city, start: start, route: route, bankedKm: state.bankedKm + max(0, recovered))
    }

    /// Uses a route that was just previewed instead of asking Apple Maps for it twice.
    private func route(from start: Coordinate, to city: City, preview: RoutePreview?) async -> RouteResult {
        if let preview, preview.city.id == city.id, preview.start == start { return preview.route }
        return await routeProvider(start, city.coordinate)
    }

    func setDestination(_ city: City, preview: RoutePreview? = nil) async {
        guard state.currentLeg == nil, !isRouting, let origin = state.currentCity, origin.id != city.id else { return }
        let request = startRouting()
        defer { if routingRequest == request { cancelRouting() } }
        let route = await route(from: origin.coordinate, to: city, preview: preview)
        guard routingRequest == request, !Task.isCancelled, state.currentLeg == nil else { return }
        guard route.isUsable else {
            routeError = "We couldn’t find a road to \(city.name). Check your connection or choose another city. Your progress is safe."
            return
        }
        var leg = Leg(from: origin, to: city, path: route.path, totalKm: max(route.km, 0.01),
                      mode: route.mode, startedAt: clock())
        // Spend any distance banked from overshooting the previous city.
        let used = min(state.bankedKm, leg.totalKm)
        leg.progressKm = used
        state.bankedKm -= used
        let stamps = used > 0 ? collectCities(along: leg.slice(fromKm: 0, toKm: used), at: clock()) : []
        if leg.isComplete || Leg.arrives(movedKm: used, remainingKm: leg.remainingKm) {
            arrive(leg, stamps: stamps)
        } else {
            state.currentLeg = leg
        }
    }

    /// Switch destination, even mid-route: the new route starts from where you are now.
    func changeDestination(_ city: City, preview: RoutePreview? = nil) async {
        guard !isRouting, state.activeRun == nil else { return }
        guard let oldLeg = state.currentLeg else { await setDestination(city, preview: preview); return }
        guard oldLeg.to.id != city.id || oldLeg.mode == .greatCircle else { return }
        let request = startRouting()
        defer { if routingRequest == request { cancelRouting() } }
        let repairingLegacyRoute = oldLeg.mode == .greatCircle
        let start = repairingLegacyRoute ? oldLeg.from.coordinate : oldLeg.currentCoordinate
        let route = await route(from: start, to: city, preview: preview)
        guard routingRequest == request, !Task.isCancelled, state.currentLeg?.id == oldLeg.id else { return }
        guard route.isUsable else {
            routeError = "We couldn’t find a road to \(city.name). Check your connection or choose another city. Your current journey is unchanged."
            return
        }
        let origin = !repairingLegacyRoute && oldLeg.progressKm > 0.01 ? await makeSpot(at: start) : oldLeg.from
        guard routingRequest == request, !Task.isCancelled, state.currentLeg?.id == oldLeg.id else { return }
        state.currentCity = origin
        var replacement = Leg(from: origin, to: city, path: route.path, totalKm: route.km,
                              mode: route.mode, startedAt: clock())
        // An unsupported old route may have left the avatar offshore. Recover
        // from its last known city and carry already-earned distance onto roads.
        if repairingLegacyRoute { state.bankedKm += max(0, oldLeg.progressKm) }
        let used = min(state.bankedKm, replacement.totalKm)
        replacement.progressKm = used
        state.bankedKm -= used
        let stamps = used > 0 ? collectCities(along: replacement.slice(fromKm: 0, toKm: used), at: clock()) : []
        if replacement.isComplete || Leg.arrives(movedKm: used, remainingKm: replacement.remainingKm) {
            arrive(replacement, stamps: stamps)
        } else {
            state.currentLeg = replacement
        }
    }

    private func makeSpot(at c: Coordinate, name: String? = nil) async -> City {
        var resolved = name
        if resolved == nil { resolved = await placeNamer(c) }
        return City(id: "spot-\(UUID().uuidString)", name: resolved ?? "Trailside",
                    region: "Somewhere along the way", emoji: "📍", coordinate: c)
    }

    private func nearbyCity(_ c: Coordinate) -> City? {
        Cities.all
            .map { ($0, Geo.distanceKm($0.coordinate, c)) }
            .filter { $0.1 <= $0.0.passportRadiusKm }
            .min { $0.1 < $1.1 }?.0
    }

    /// Adds a city to the passport. Returns true if it's new.
    @discardableResult
    private func collect(_ city: City) -> Bool {
        guard !state.cities.contains(where: { $0.city.id == city.id }) else { return false }
        state.cities.append(CollectedCity(city: city, date: clock()))
        return true
    }

    /// Credit every catalogue city passed through, not just the final coordinate.
    @discardableResult
    private func collectCities(along path: [Coordinate], at date: Date) -> [City] {
        let known = Set(state.cities.map { $0.city.id })
        let added = Cities.all.filter { !known.contains($0.id)
            && Geo.distanceKm(from: $0.coordinate, to: path) <= $0.passportRadiusKm }
        if !added.isEmpty { state.cities += added.map { CollectedCity(city: $0, date: date) } }
        return added
    }

    /// Upgrade existing passports once, using the paths already saved on device.
    /// Tickets count too. This repairs missed stamps without requiring another run.
    private func reconcilePassport() {
        guard state.passportRulesVersion != 1 else { return }
        for run in state.runs { collectCities(along: run.path, at: run.endDate) }
        for ride in state.transits { collectCities(along: ride.path, at: ride.date) }
        for leg in state.completedLegs where leg.mode != .greatCircle {
            collectCities(along: leg.path, at: leg.arrivedAt ?? leg.startedAt)
            collect(leg.to)
        }
        if let city = state.currentCity, Cities.city(id: city.id) != nil { collect(city) }
        if let leg = state.currentLeg, leg.mode != .greatCircle, leg.progressKm > 0 {
            collectCities(along: leg.slice(fromKm: 0, toKm: leg.progressKm), at: clock())
        }
        state.passportRulesVersion = 1
    }

    /// `stamps` are cities this same run or ride already added: a passport area is wide enough
    /// that a city is usually stamped just before the runner reaches its centre.
    private func arrive(_ leg: Leg, stamps: [City]) {
        // Only a real arrival counts as having been here. A stamp may be from the outskirts.
        let beenHere = state.profile?.homeCityID == leg.to.id || state.completedLegs.contains { $0.to.id == leg.to.id }
        var done = leg
        done.progressKm = done.totalKm
        done.arrivedAt = clock()
        state.completedLegs.append(done)
        state.currentLeg = nil
        state.currentCity = done.to
        if collect(done.to) || stamps.contains(where: { $0.id == done.to.id }) {
            arrivalVisit = .new
        } else {
            arrivalVisit = beenHere ? .returning : .alreadyStamped
        }
        arrivedCity = done.to
    }

    /// Advances the runner along the current leg (overflow is banked).
    private func advance(by km: Double, stamps: [City] = []) {
        guard var leg = state.currentLeg else {
            state.bankedKm += km
            return
        }
        let moved = min(km, leg.remainingKm)
        let stamps = stamps + collectCities(along: leg.slice(fromKm: leg.progressKm, toKm: leg.progressKm + moved), at: clock())
        leg.progressKm += moved
        state.bankedKm += km - moved
        if leg.isComplete || Leg.arrives(movedKm: moved, remainingKm: leg.remainingKm) {
            arrive(leg, stamps: stamps)
        } else {
            state.currentLeg = leg
        }
    }

    // MARK: - Planning runs

    /// The stretch of the journey a run of `km` would cover.
    func journeyRoute(km: Double) -> (route: [Coordinate], routeKm: Double)? {
        guard let leg = state.currentLeg, km > 0 else { return nil }
        let routeKm = min(km, leg.remainingKm)
        return (leg.slice(fromKm: leg.progressKm, toKm: leg.progressKm + routeKm), routeKm)
    }

    /// A real-world route from the runner toward any point (fit it with `Geo.fit`).
    func rawRoute(to target: Coordinate) async -> [Coordinate] {
        let result = await routeProvider(currentCoordinate, target)
        return result.isUsable ? result.path : []
    }

    /// Picks a point roughly `km` of running away in a compass direction.
    func exploreTarget(bearing: Double, km: Double) -> Coordinate {
        // Streets wind, so aim a bit short of the full distance.
        Geo.destination(from: currentCoordinate, bearing: bearing, km: km * 0.7)
    }

    // MARK: - Starting runs

    func startRun(km: Double, studyGoal: String? = nil, pomodoro: Pomodoro? = nil) {
        guard state.activeRun == nil, km > 0, let leg = state.currentLeg,
              leg.mode != .greatCircle, let plan = journeyRoute(km: km) else {
            if state.currentLeg?.mode == .greatCircle {
                routeError = "This older journey needs a road route. Choose a destination again to continue safely."
            }
            return
        }
        begin(ActiveRun(kind: .journey, startDate: clock(), duration: durationFor(km: km), warp: warp,
                        plannedKm: km, paceSecPerKm: pace, route: plan.route, routeKm: plan.routeKm,
                        legID: leg.id, startProgressKm: leg.progressKm,
                        studyGoal: StudyGoal.normalized(studyGoal), pomodoro: pomodoro))
        studyGoalDraft = ""
    }

    /// A free run along `route` (already fit to `km`).
    func startExplore(route: [Coordinate], km: Double, studyGoal: String? = nil) {
        guard state.activeRun == nil, route.count >= 2, km > 0 else { return }
        begin(ActiveRun(kind: .explore, startDate: clock(), duration: durationFor(km: km), warp: warp,
                        plannedKm: km, paceSecPerKm: pace, route: route, routeKm: Track(route).totalKm,
                        studyGoal: StudyGoal.normalized(studyGoal)))
        studyGoalDraft = ""
    }

    func createInvite(km: Double, startsIn: TimeInterval) -> GroupInvite {
        GroupInvite(host: publicName, start: clock().addingTimeInterval(startsIn),
                    km: km, paceSecPerKm: pace)
    }

    /// Shared timer, personal road route. Late joiners finish with the group.
    func startGroupRun(_ invite: GroupInvite, studyGoal: String? = nil) async {
        guard state.activeRun == nil, !isStartingGroup else { return }
        let version = journeyVersion
        let cameFromLobby = lobbyInvite?.id == invite.id
        isStartingGroup = true
        defer { if journeyVersion == version { isStartingGroup = false } }
        let start = max(clock(), invite.start)
        guard start < invite.end else { return }
        let km = invite.km * invite.end.timeIntervalSince(start) / invite.duration

        guard let leg = state.currentLeg, leg.mode != .greatCircle, let plan = journeyRoute(km: km) else {
            routeError = "Choose your own city destination before joining the group. Everyone keeps their own journey."
            return
        }
        var run = ActiveRun(kind: .journey, startDate: start, duration: 0, plannedKm: km,
                            paceSecPerKm: invite.paceSecPerKm, route: plan.route, routeKm: plan.routeKm,
                            legID: leg.id, startProgressKm: leg.progressKm)
        guard journeyVersion == version, !Task.isCancelled, state.activeRun == nil,
              !cameFromLobby || lobbyInvite?.id == invite.id else { return }
        run.duration = invite.end.timeIntervalSince(start)
        run.group = invite
        run.studyGoal = StudyGoal.normalized(studyGoal)
        lobbyInvite = nil
        begin(run)
        studyGoalDraft = ""
    }

    private func begin(_ run: ActiveRun) {
        if state.pendingCrewAttendance?.sessionID.lowercased() != run.group?.id.lowercased() {
            state.pendingCrewAttendance = nil
        }
        runActivityCompletion = nil
        state.activeRun = run
        arrivedCity = nil
        synchronizeRunServices()
    }

    var blockingEndDate: Date? {
        guard let run = state.activeRun, !run.isPaused else { return nil }
        return run.nextBreakDate ?? run.realEndDate
    }

    /// Reconcile services on start/resume and after restoring a session.
    func synchronizeRunServices() {
        appBlocker?.synchronize(until: blockingEndDate)
        scheduleRunAlerts()
    }

    private func scheduleRunAlerts() {
        guard notificationsEnabled else { return }
        Notifier.cancel(Notifier.runIDs)
        guard let run = state.activeRun else { return }
        if let breakEnd = run.breakEndsAt, run.group == nil || breakEnd < run.realEndDate {
            Notifier.schedule(id: Notifier.breakID, at: breakEnd, title: "Break’s over",
                              body: "Ready to keep studying? Open Roam and tap Resume. No study time counts until you do.")
        }
        // Roam may be suspended when a block ends, so its whole break is scheduled ahead.
        if let start = run.nextBreakDate, let rest = run.pomodoro?.rest {
            Notifier.schedule(id: Notifier.breakStartID, at: start, title: "Time for a break",
                              body: "That’s one study block done. Take a breather.")
            Notifier.schedule(id: Notifier.breakID, at: start.addingTimeInterval(rest), title: "Break’s over",
                              body: "Open Roam and tap Resume for your next study block.")
            return
        }
        guard !run.isPaused || run.group != nil else { return }
        Notifier.schedule(id: Notifier.finishID, at: run.realEndDate,
                          title: run.group == nil ? "🏁 Session complete!" : "🏁 Group session finished!",
                          body: "Open Roam to see how long you studied and how far you travelled.")
    }

    /// Starts a scheduled break at the moment its study block ended, however late Roam notices.
    private func startDueBreak() {
        guard var run = state.activeRun, run.backgroundedAt == nil,
              let start = run.nextBreakDate, clock() >= start else { return }
        beginBreak(&run, at: start)
    }

    private func beginBreak(_ run: inout ActiveRun, at start: Date) {
        run.pausedAt = start
        run.breakLength = run.pomodoro?.rest
        run.breaksTaken = (run.breaksTaken ?? 0) + 1
        run.breakIsScheduled = true
        state.activeRun = run
        synchronizeRunServices()
    }

    func pauseRun() {
        startDueBreak()
        guard var run = state.activeRun, !run.isPaused, run.backgroundedAt == nil else { return }
        let now = clock()
        guard now < run.realEndDate else { tick(); return }
        guard now >= run.startDate else { return }
        if run.isDueForBreak(at: now) { beginBreak(&run, at: now); return }
        run.pausedAt = now
        run.breakLength = nil
        state.activeRun = run
        synchronizeRunServices()
    }

    /// Adds five minutes to the current break, counting from now if it has already run out.
    func extendBreak() {
        guard var run = state.activeRun, let pausedAt = run.pausedAt, let breakEnd = run.breakEndsAt else { return }
        run.breakLength = max(clock(), breakEnd).addingTimeInterval(ActiveRun.defaultBreak).timeIntervalSince(pausedAt)
        state.activeRun = run
        synchronizeRunServices()
    }

    func resumeRun() {
        guard var run = state.activeRun, let pausedAt = run.pausedAt else { return }
        let now = clock()
        if run.group != nil, now >= run.realEndDate {
            finishRun(at: run.realEndDate, completed: true)
            return
        }
        run.pausedDuration = run.totalPausedDuration + max(0, now.timeIntervalSince(pausedAt))
        run.pausedAt = nil
        run.breakLength = nil
        run.breakIsScheduled = nil
        state.activeRun = run
        synchronizeRunServices()
    }

    // MARK: - Finishing runs

    /// Ends the active run, crediting distance for the (study) time actually spent.
    func finishRun(at end: Date? = nil, completed: Bool? = nil, cheated: Bool = false, byStrictMode: Bool = false) {
        guard let run = state.activeRun else { return }
        let realEnd = min(end ?? clock(), run.realEndDate)
        let elapsed = run.elapsed(at: realEnd)
        let fraction = run.duration > 0 ? elapsed / run.duration : 1
        let didComplete = completed ?? (fraction >= 1 - 1e-9)
        let km = run.plannedKm * fraction

        let track = Track(run.route)
        let path = run.donePath(at: realEnd, track: track)
        let stamps = collectCities(along: path, at: realEnd)
        if let stamp = stamps.last {
            arrivedCity = stamp
            arrivalVisit = stamp.id == state.currentLeg?.to.id ? .edge : .onTheWay
        }
        let endCoordinate = run.coordinate(at: realEnd, track: track)
        let leg = state.currentLeg

        let base = km * Self.coinsPerKm
        let coins = Int((didComplete ? base * 1.2 : base * 0.5).rounded())

        let from: String
        let to: String
        switch run.kind {
        case .journey:
            from = leg?.from.name ?? ""
            to = leg?.to.name ?? ""
        case .explore:
            from = (leg == nil || (leg?.progressKm ?? 0) < 0.01) ? (state.currentCity?.name ?? "Trailside") : "Trailside"
            to = ""
        }

        var attendance = state.pendingCrewAttendance
        if let invite = run.group, invite.isSocial, let userID = accountID {
            if attendance == nil {
                attendance = CrewAttendance(sessionID: invite.id, capturedAt: .distantPast, people: [])
            }
            attendance?.people.removeAll { $0.id == userID }
            attendance?.people.insert(CrewAttendance.Person(id: userID, username: publicName,
                status: didComplete ? .finished : .left, studySeconds: elapsed), at: 0)
        }
        let record = RunRecord(crewAttendance: attendance,
                               startDate: run.startDate, endDate: run.startDate.addingTimeInterval(elapsed),
                               plannedKm: run.plannedKm, distanceKm: km, paceSecPerKm: run.paceSecPerKm,
                               path: path, legFrom: from, legTo: to,
                               completed: didComplete, groupHost: run.group?.host, groupID: run.group?.id,
                                distractions: run.distractions, coins: coins, explore: run.kind == .explore,
                                studyGoal: run.studyGoal, pomodoro: run.pomodoro, breaksTaken: run.breaksTaken,
                                cheated: cheated || run.warp > 1 ? true : nil,
                                endedByStrictMode: byStrictMode ? true : nil)

        runActivityCompletion = RunActivityCompletion(run: run, record: record, endedAt: realEnd)

        if let invite = run.group, invite.isSocial {
            var pending = state.pendingCrewContributions ?? []
            pending.removeAll { $0.invite.id == invite.id || $0.invite.end.addingTimeInterval(86_400) < clock() }
            pending.append(CrewFinalContribution(invite: invite, seconds: elapsed, completed: didComplete,
                                                 origin: crewOrigin, destination: crewDestination))
            state.pendingCrewContributions = Array(pending.suffix(20))
        }

        appBlocker?.stop()
        state.activeRun = nil
        state.pendingCrewAttendance = nil
        state.coins += coins
        state.runs.insert(record, at: 0)
        finishedRunID = record.id
        if notificationsEnabled { Notifier.cancel(Notifier.runIDs) }

        switch run.kind {
        case .journey:
            advance(by: km, stamps: stamps)
            // Known without a lookup, so an arrival still counts as one offline.
            if let leg, state.currentLeg == nil { state.runs[0].endPlace = leg.to.name }
            pendingWork = Task { _ = await self.nameRun(record.id, start: nil, end: endCoordinate) }
        case .explore:
            let start = run.route.first
            let named = from == "Trailside"
            pendingWork = Task {
                await self.finishExplore(record.id, start: named ? start : nil, end: endCoordinate, moved: km > 0.01)
            }
        }
    }

    func recordGoalOutcome(_ outcome: StudyGoalOutcome, for runID: UUID) {
        guard let index = state.runs.firstIndex(where: { $0.id == runID }),
              StudyGoal.normalized(state.runs[index].studyGoal) != nil else { return }
        state.runs[index].goalOutcome = outcome
    }

    /// The last goal set, if it was left unfinished. Newest runs come first.
    var goalToContinue: String? {
        guard let last = state.runs.first(where: { StudyGoal.normalized($0.studyGoal) != nil }),
              last.goalOutcome == .partly || last.goalOutcome == .notYet else { return nil }
        return StudyGoal.normalized(last.studyGoal)
    }

    func setActiveStudyGoal(_ text: String?, for runID: UUID) {
        guard state.activeRun?.id == runID else { return }
        state.activeRun?.studyGoal = StudyGoal.normalized(text)
        goalPromptRunID = nil
    }

    func saveCrewAttendance(_ attendance: CrewAttendance, for recordID: UUID? = nil) {
        if let recordID {
            guard let index = state.runs.firstIndex(where: { $0.id == recordID
                && $0.groupID?.lowercased() == attendance.sessionID.lowercased() }) else { return }
            let existing = state.runs[index].crewAttendance
            state.runs[index].crewAttendance = existing?.merging(attendance) ?? attendance
        } else if state.activeRun?.group?.id.lowercased() == attendance.sessionID.lowercased() {
            // Keep this outside ActiveRun: saving a roster must not trigger the
            // run-change heartbeat observer and create a publish feedback loop.
            state.pendingCrewAttendance = state.pendingCrewAttendance?.merging(attendance) ?? attendance
        }
    }

    /// Reverse-geocodes a run's end (and optionally start), collecting new places.
    private func nameRun(_ id: UUID, start: Coordinate?, end: Coordinate) async -> String? {
        let version = journeyVersion
        let endName = await placeNamer(end)
        var startName: String?
        if let start { startName = await placeNamer(start) }
        guard journeyVersion == version, !Task.isCancelled,
              let i = state.runs.firstIndex(where: { $0.id == id }) else { return endName }
        if let endName {
            state.runs[i].endPlace = endName
            if !state.places.contains(where: { $0.name == endName }) {
                state.places.append(Place(name: endName, date: clock()))
            }
        }
        if let startName { state.runs[i].legFrom = startName }
        return endName
    }

    /// After an explore run the runner stays where they finished; the journey re-routes from there.
    private func finishExplore(_ id: UUID, start: Coordinate?, end: Coordinate, moved: Bool) async {
        let version = journeyVersion
        let endName = await nameRun(id, start: start, end: end)
        guard journeyVersion == version, !Task.isCancelled, moved else { return }
        let destination = state.currentLeg?.to

        if let city = nearbyCity(end) {
            if collect(city) {
                arrivedCity = city
                arrivalVisit = .edge
            }
            if let leg = state.currentLeg, leg.to.id == city.id,
               Geo.distanceKm(end, city.coordinate) < 0.1 {
                arrive(leg, stamps: arrivalVisit == .edge ? [arrivedCity].compactMap { $0 } : [])
                return
            }
            state.currentLeg = nil
            // A forgiving stamp area must not snap a legacy free run back to
            // the city centre. The next route starts from the actual finish.
            state.currentCity = City(id: city.id, name: city.name, region: city.region,
                                     emoji: city.emoji, coordinate: end)
        } else {
            state.currentLeg = nil
            let spot = await makeSpot(at: end, name: endName)
            guard journeyVersion == version, !Task.isCancelled else { return }
            state.currentCity = spot
        }
        if let destination, destination.id != state.currentCity?.id {
            await setDestination(destination)
        }
    }

    /// Called every second while running, and on launch.
    func tick() {
        startDueBreak()
        guard let run = state.activeRun, run.backgroundedAt == nil else { return }
        guard !run.isPaused || run.group != nil else { return }
        if clock() >= run.realEndDate { finishRun(at: run.realEndDate, completed: true) }
    }

    // MARK: - Focus / strict mode

    /// Whether strict mode ends the run if the person who left at `leftAt` stays away.
    /// It doesn't when a break or the finish comes first.
    func leavingEndsRun(_ run: ActiveRun, leftAt: Date) -> Bool {
        state.profile?.strictMode == true
            && leftAt.addingTimeInterval(Self.strictGrace) < run.nextBreakDate ?? run.realEndDate
    }

    func appDidBackground() {
        startDueBreak()
        guard var run = state.activeRun, !run.isPaused, run.backgroundedAt == nil else { return }
        let now = clock()
        guard now < run.realEndDate else { return }
        run.backgroundedAt = now
        run.distractions += 1
        state.activeRun = run
        if notificationsEnabled, leavingEndsRun(run, leftAt: now) {
            // The run ends in a minute, so its later alerts would be wrong. Coming back restores them.
            Notifier.cancel(Notifier.runIDs)
            // Late enough that locking the phone, which cancels this, is noticed first.
            Notifier.schedule(id: Notifier.strictID, at: now.addingTimeInterval(20),
                              title: "Your runner is waiting",
                              body: "Come back to Roam in the next 40 seconds or your session ends.")
        }
    }

    /// A locked phone is good studying, so it doesn't count as leaving. Called only when iOS confirms the
    /// lock; when Roam can't tell, the ordinary minute still applies.
    func phoneDidLock() {
        guard var run = state.activeRun, let leftAt = run.backgroundedAt, run.lockedAt == nil,
              clock().timeIntervalSince(leftAt) <= Self.strictGrace else { return }
        run.lockedAt = clock()
        run.distractions = max(0, run.distractions - 1)
        state.activeRun = run
        scheduleRunAlerts() // Drops the strict warning and restores the finish alert.
    }

    func appDidBecomeActive() {
        guard var run = state.activeRun else { return }
        if notificationsEnabled { Notifier.cancel([Notifier.strictID]) }
        if let leftAt = run.backgroundedAt {
            let locked = run.lockedAt != nil
            run.backgroundedAt = nil
            run.lockedAt = nil
            state.activeRun = run
            if !locked, leavingEndsRun(run, leftAt: leftAt) {
                if clock() > leftAt.addingTimeInterval(Self.strictGrace) {
                    // Strict mode: you stopped running when you left the app.
                    finishRun(at: leftAt, completed: false, byStrictMode: true)
                    return
                }
                scheduleRunAlerts()
            }
        }
        tick()
    }

    // MARK: - Shop

    func canBuy(_ item: Transit) -> Bool {
        ticketBlock(item) == nil
    }

    @discardableResult
    func buy(_ item: Transit) -> RideReceipt? {
        guard canBuy(item), let leg = state.currentLeg else { return nil }
        let stamps = state.cities.count
        arrivedCity = nil // Left over from an earlier arrival, this ride may not reach a city.
        let km = min(item.km ?? leg.remainingKm, leg.remainingKm)
        state.coins -= item.price
        let ride = TransitRecord(date: clock(), kind: item, km: km, legFrom: leg.from.name, legTo: leg.to.name,
                                 path: leg.slice(fromKm: leg.progressKm, toKm: leg.progressKm + km))
        state.transits.insert(ride, at: 0)
        advance(by: km)
        return RideReceipt(ride: ride, newCities: state.cities.dropFirst(stamps).map(\.city),
                           remainingKm: state.currentLeg?.remainingKm ?? 0, coinsLeft: state.coins)
    }

    // MARK: - Cheats 🕹️

    @discardableResult
    func redeem(code: String) -> Bool {
        guard cheatsAllowed, code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == Self.cheatCode else { return false }
        state.cheats.unlocked = true
        if state.cheats.warp <= 1 { state.cheats.warp = 60 }
        return true
    }

    /// Instantly completes the active run as if the full time was studied.
    func cheatFinishRun() {
        guard cheatsActive, var run = state.activeRun else { return }
        run.pomodoro = nil // Skips the remaining breaks too.
        run.pausedAt = nil
        state.activeRun = run
        finishRun(at: run.realEndDate, completed: true, cheated: true)
    }

    func cheatAddCoins() {
        guard cheatsActive else { return }
        state.coins += 1_000
    }

    func cheatTeleport() {
        guard cheatsActive, let leg = state.currentLeg else { return }
        advance(by: leg.remainingKm)
    }

    /// Back-fills a week of runs (ending with an 8-hour finals-season ultra).
    func addSampleRuns() async {
        guard state.activeRun == nil else { return }
        let realClock = clock
        defer { clock = realClock }
        var t = realClock().addingTimeInterval(-6 * 86_400)
        for km in [5.0, 10, 21.0975, 80] {
            clock = { t }
            if state.currentLeg != nil {
                startRun(km: km)
            } else {
                let raw = await rawRoute(to: exploreTarget(bearing: .random(in: 0..<360), km: km))
                startExplore(route: Geo.fit(raw, toKm: km), km: km)
            }
            guard let run = state.activeRun else { break }
            t = run.realEndDate
            finishRun(cheated: true)
            await pendingWork?.value
            t += 86_400
        }
        finishedRunID = nil
        arrivedCity = nil
    }

    // MARK: - Demo data (DEBUG launch arguments: -demo, -demoRun, -demoSummary)

    #if DEBUG
    /// Demo / marketing staging. Flags (all optional, fresh install only):
    ///   -demo                 seed a profile (+ a week of sample sessions toward Montréal)
    ///   -demoHome <cityID>    start somewhere other than Waterloo
    ///   -noSamples            skip the destination + sample sessions
    ///   -warp <n>             unlock cheats with an n× time warp
    ///   -exportCards          write the longest run's share cards to Documents
    ///   -demoSummary / -demoRun / -demoLobby   open those screens
    ///   -demoExploreTo <lat,lon>   start a 5K explore run toward a point
    func seedDemoIfRequested() async {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-demo"), state.profile == nil else { return }
        func value(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        let home = value("-demoHome").flatMap(Cities.city(id:)) ?? Cities.waterloo
        completeOnboarding(name: "Patrick", home: home, pace: 360)
        state.cheats = Cheats(unlocked: false, warp: 1)
        if !args.contains("-noSamples") {
            await setDestination(Cities.city(id: "montreal")!)
            await addSampleRuns()
        }
        if let w = value("-warp").flatMap(Double.init) {
            state.cheats = Cheats(unlocked: true, warp: w)
        }
        if args.contains("-exportCards") { await exportShareCards() }
        if args.contains("-demoSummary") { finishedRunID = longestRun?.id }
        if args.contains("-demoRun") { startRun(km: 5) }
        if args.contains("-demoLobby") { lobbyInvite = createInvite(km: 5, startsIn: 90) }
        if let target = value("-demoExploreTo") {
            let parts = target.split(separator: ",").compactMap { Double($0) }
            if parts.count == 2 {
                let raw = await rawRoute(to: Coordinate(lat: parts[0], lon: parts[1]))
                startExplore(route: Geo.fit(raw, toKm: 5), km: 5)
            }
        }
    }

    /// Writes the longest run's share cards to Documents (for marketing assets).
    private func exportShareCards() async {
        guard let record = longestRun else { return }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let map = await MapSnapshot.make(path: record.path, size: ShareCardView.size, accent: Theme.uiOrange)
        for style in ShareStyle.allCases {
            let image = ShareCardRenderer.render(record, style: style, mapImage: map)
            try? image?.pngData()?.write(to: docs.appendingPathComponent("card-\(style.rawValue.lowercased()).png"))
        }
    }
    #endif
}
