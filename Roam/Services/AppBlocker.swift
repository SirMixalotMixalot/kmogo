import FamilyControls
import Observation
import Foundation

/// Uses opaque Screen Time tokens; app names and browsing history stay private.
@MainActor @Observable
final class AppBlocker {
    static let shared = AppBlocker()
    private let screenTime: ScreenTimeAccess
    private let defaults: UserDefaults
    var enabled: Bool {
        didSet { defaults.set(enabled, forKey: BlockingPreferences.enabledKey) }
    }
    var selection: FamilyActivitySelection {
        didSet {
            if let data = try? JSONEncoder().encode(selection) {
                defaults.set(data, forKey: "blocking.selection")
            }
        }
    }
    #if targetEnvironment(simulator)
    static let isSimulatorDemo = true
    var demoAuthorized: Bool { get { authorized } set { authorized = newValue } }
    var demoApps: Set<String> = []
    var demoBlockingUntil: Date?
    #else
    static let isSimulatorDemo = false
    #endif

    var errorMessage: String?
    var requesting = false
    /// Kept here so screens update when access is given or taken away.
    private(set) var authorized = false
    /// Access from an earlier launch is being confirmed. Until iOS answers, assume it still stands.
    private(set) var restoringAccess = false
    /// When the current stretch of studying ends, or nil when nothing should be blocked.
    private var runEnd: Date?
    var hasSelection: Bool {
        #if targetEnvironment(simulator)
        return !demoApps.isEmpty
        #else
        return !selection.applicationTokens.isEmpty || !selection.categoryTokens.isEmpty || !selection.webDomainTokens.isEmpty
        #endif
    }

    /// Screen Time access is allowed and something is chosen. Until then nothing can be blocked.
    var isSetUp: Bool { (authorized || restoringAccess) && hasSelection }
    /// Whether runs really block apps.
    var isOn: Bool { enabled && isSetUp }
    var selectionSummary: String {
        func count(_ n: Int, _ one: String, _ many: String) -> String? { n == 0 ? nil : "\(n) \(n == 1 ? one : many)" }
        #if targetEnvironment(simulator)
        let parts = [count(demoApps.count, "sample app", "sample apps")]
        #else
        let parts = [count(selection.applicationTokens.count, "app", "apps"),
                     count(selection.categoryTokens.count, "category", "categories"),
                     count(selection.webDomainTokens.count, "website", "websites")]
        #endif
        return parts.compactMap { $0 }.joined(separator: " · ") + " selected"
    }

    init(screenTime: ScreenTimeAccess? = nil, defaults: UserDefaults = .standard) {
        #if targetEnvironment(simulator)
        self.screenTime = screenTime ?? DemoScreenTime()
        #else
        self.screenTime = screenTime ?? DeviceScreenTime()
        #endif
        self.defaults = defaults
        enabled = BlockingPreferences.isEnabled(in: defaults)
        selection = defaults.data(forKey: "blocking.selection")
            .flatMap { try? JSONDecoder().decode(FamilyActivitySelection.self, from: $0) } ?? FamilyActivitySelection()
        authorized = self.screenTime.isApproved
        self.screenTime.onChange = { [weak self] in self?.accessChanged() }
    }

    func authorize() async -> Bool {
        requesting = true
        defer { requesting = false }
        do {
            try await screenTime.requestAccess()
            authorized = true
            return true
        } catch {
            errorMessage = "Screen Time access wasn’t granted. You can try again to enable app blocking."
            return false
        }
    }

    /// iOS forgets the access status each time Roam opens and only fills it in after a request, so
    /// ask again for anyone who has blocking on and apps chosen. Nobody else is ever asked here.
    /// Call before `synchronize`, so a run that was already going keeps its blocked apps meanwhile.
    @discardableResult
    func restoreAccess() -> Task<Void, Never>? {
        guard enabled, hasSelection, !authorized, !restoringAccess else { return nil }
        restoringAccess = true
        return Task {
            do {
                try await screenTime.requestAccess()
                authorized = true
            } catch {
                authorized = false
                // Saying no turns blocking off, so the prompt doesn't return at every launch.
                if case .authorizationCanceled? = error as? FamilyControlsError { enabled = false }
                if let runEnd, runEnd > Date() {
                    errorMessage = "App blocking is off for this run because Roam couldn’t get Screen Time access. You can set it up again after the run."
                }
            }
            restoringAccess = false
            applyBlocking()
        }
    }

    private func accessChanged() {
        guard authorized != screenTime.isApproved else { return }
        authorized = screenTime.isApproved
        applyBlocking()
    }

    func stop() {
        runEnd = nil
        unblock()
    }

    func synchronize(until end: Date?) {
        runEnd = end
        applyBlocking()
    }

    private func applyBlocking() {
        guard enabled, hasSelection, let runEnd, runEnd > Date() else { return unblock() }
        guard authorized else {
            // Apps blocked before a relaunch stay blocked until iOS answers. Their unlock is still scheduled.
            if !restoringAccess { unblock() }
            return
        }
        unblock()
        do {
            try screenTime.block(selection, until: runEnd)
            #if targetEnvironment(simulator)
            demoBlockingUntil = runEnd
            #endif
        } catch {
            errorMessage = "App blocking couldn’t start for this run. Your apps remain available. Try starting another run."
        }
    }

    private func unblock() {
        screenTime.unblock()
        #if targetEnvironment(simulator)
        demoBlockingUntil = nil
        #endif
    }
}
