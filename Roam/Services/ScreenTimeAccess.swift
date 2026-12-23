import Combine
import DeviceActivity
import FamilyControls
import Foundation
import ManagedSettings

/// The parts of Screen Time that app blocking uses, so its rules can be tested without a device.
@MainActor
protocol ScreenTimeAccess: AnyObject {
    /// Always false at launch: iOS only fills this in after a request succeeds.
    var isApproved: Bool { get }
    /// Called after the answer changes, including when access is turned off in Settings.
    var onChange: (() -> Void)? { get set }
    /// Shows Apple's prompt only to someone who hasn't already allowed access.
    func requestAccess() async throws
    /// Schedules iOS knows about, and when each will next end. Nil means it is already over.
    var schedules: [String: Date?] { get }
    /// Has the monitor extension told when `end` comes, even if Roam isn't running.
    func startSchedule(_ name: String, until end: Date) throws
    /// iOS also reports the end of a schedule that is stopped early.
    func stopSchedules(_ names: [String])
    func shield(_ selection: FamilyActivitySelection)
    func clearShields()
}

extension ScreenTimeAccess {
    /// Throws without blocking anything more if the unlock at `end` can't be scheduled.
    func block(_ selection: FamilyActivitySelection, until end: Date) throws {
        let known = schedules, newest = known.keys.max()
        var name = newest ?? ""
        // A schedule that already ends with this run is left alone. Otherwise the new one starts before the
        // old one stops, so the monitor extension always finds the one that will unblock.
        if let ends = known[name] ?? nil, abs(ends.timeIntervalSince(end)) < 1 {} else {
            name = BlockingSchedule.name(after: newest)
            try startSchedule(name, until: end)
        }
        stopSchedules(known.keys.filter { $0 != name })
        shield(selection)
    }

    /// The schedule is left to run out. Stopping it here would have the extension unblock apps a moment
    /// later, when the next run may have started. Its end finds nothing to do.
    func unblock() { clearShields() }
}

final class DeviceScreenTime: ScreenTimeAccess {
    var onChange: (() -> Void)?
    private let settings = ManagedSettingsStore(named: .init("roam.focus"))
    private let center = DeviceActivityCenter()
    private var statusChanges: AnyCancellable?

    init() {
        // The value is published before it is stored, so read it on the next pass of the main queue.
        statusChanges = AuthorizationCenter.shared.$authorizationStatus
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.onChange?() } }
    }

    var isApproved: Bool { AuthorizationCenter.shared.authorizationStatus == .approved }

    func requestAccess() async throws {
        try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
    }

    var schedules: [String: Date?] {
        Dictionary(center.activities.map { ($0.rawValue, center.schedule(for: $0)?.nextInterval?.end) }) { first, _ in first }
    }

    func startSchedule(_ name: String, until end: Date) throws {
        try center.startMonitoring(DeviceActivityName(name), during: Self.schedule(until: end))
    }

    static func schedule(until end: Date) -> DeviceActivitySchedule {
        // Device Activity requires a 15-minute interval. Only its end callback is used,
        // allowing even short runs to release their shields while Roam is suspended.
        let start = min(Date(), end.addingTimeInterval(-16 * 60))
        let calendar = Calendar.current
        let components: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
        return DeviceActivitySchedule(
            intervalStart: calendar.dateComponents(components, from: start),
            intervalEnd: calendar.dateComponents(components, from: end), repeats: false)
    }

    func stopSchedules(_ names: [String]) {
        // An empty list would mean every schedule.
        if !names.isEmpty { center.stopMonitoring(names.map { DeviceActivityName($0) }) }
    }

    func shield(_ selection: FamilyActivitySelection) {
        settings.shield.applications = selection.applicationTokens.isEmpty ? nil : selection.applicationTokens
        settings.shield.applicationCategories = selection.categoryTokens.isEmpty ? nil : .specific(selection.categoryTokens)
        settings.shield.webDomains = selection.webDomainTokens.isEmpty ? nil : selection.webDomainTokens
        settings.shield.webDomainCategories = selection.categoryTokens.isEmpty ? nil : .specific(selection.categoryTokens)
    }

    func clearShields() { settings.clearAllSettings() }
}

#if targetEnvironment(simulator)
/// The simulator has no Screen Time. Its demo access comes from Roam's own prompt instead.
final class DemoScreenTime: ScreenTimeAccess {
    var isApproved = false
    var onChange: (() -> Void)?
    func requestAccess() async throws { throw FamilyControlsError.unavailable }
    let schedules: [String: Date?] = [:]
    func startSchedule(_ name: String, until end: Date) {}
    func stopSchedules(_ names: [String]) {}
    func shield(_ selection: FamilyActivitySelection) {}
    func clearShields() {}
}
#endif
