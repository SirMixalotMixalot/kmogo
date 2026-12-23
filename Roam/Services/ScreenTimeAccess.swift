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
    /// Throws without blocking anything if the unlock at `end` can't be scheduled.
    func block(_ selection: FamilyActivitySelection, until end: Date) throws
    func unblock()
}

final class DeviceScreenTime: ScreenTimeAccess {
    var onChange: (() -> Void)?
    private let settings = ManagedSettingsStore(named: .init("roam.focus"))
    private let center = DeviceActivityCenter()
    private let activity = DeviceActivityName("roam.focus")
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

    func block(_ selection: FamilyActivitySelection, until end: Date) throws {
        // Device Activity requires a 15-minute interval. Only its end callback is used,
        // allowing even short runs to release their shields while Roam is suspended.
        let start = min(Date(), end.addingTimeInterval(-16 * 60))
        let calendar = Calendar.current
        let components: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
        // Never apply restrictions unless an independent unlock has been scheduled.
        try center.startMonitoring(activity, during: DeviceActivitySchedule(
            intervalStart: calendar.dateComponents(components, from: start),
            intervalEnd: calendar.dateComponents(components, from: end), repeats: false))
        settings.shield.applications = selection.applicationTokens.isEmpty ? nil : selection.applicationTokens
        settings.shield.applicationCategories = selection.categoryTokens.isEmpty ? nil : .specific(selection.categoryTokens)
        settings.shield.webDomains = selection.webDomainTokens.isEmpty ? nil : selection.webDomainTokens
        settings.shield.webDomainCategories = selection.categoryTokens.isEmpty ? nil : .specific(selection.categoryTokens)
    }

    func unblock() {
        center.stopMonitoring([activity])
        settings.clearAllSettings()
    }
}

#if targetEnvironment(simulator)
/// The simulator has no Screen Time. Its demo access comes from Roam's own prompt instead.
final class DemoScreenTime: ScreenTimeAccess {
    let isApproved = false
    var onChange: (() -> Void)?
    func requestAccess() async throws { throw FamilyControlsError.unavailable }
    func block(_ selection: FamilyActivitySelection, until end: Date) {}
    func unblock() {}
}
#endif
