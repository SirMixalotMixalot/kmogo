import FamilyControls
import Observation
import Foundation
import SwiftUI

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
    var demoAuthorized: Bool {
        get { authorized }
        set { (screenTime as? DemoScreenTime)?.isApproved = newValue; authorized = newValue }
    }
    var demoApps: Set<String> = []
    var demoBlockingUntil: Date?
    #else
    static let isSimulatorDemo = false
    #endif

    var errorMessage: String?
    var requesting = false
    /// Kept here so screens update when access is given or taken away.
    private(set) var authorized = false
    /// Access from an earlier launch is being confirmed. Assume it still stands until iOS answers or
    /// takes too long. Later tries don't assume anything.
    private(set) var restoringAccess = false
    private let answerLimit: Duration
    /// iOS hasn't answered a request yet. There is never a second one meanwhile, so prompts can't stack up.
    private var isAsking = false
    private var hasFailed = false
    /// Off once asking again could show someone a prompt they have already seen or refused.
    private var mayAskAgain = true
    private var mayHavePrompted = false
    private var leftRoam = false
    private var toldThisRun = false
    /// When the current stretch of studying ends, or nil when nothing should be blocked.
    private var runEnd: Date?
    /// The end apps are blocked until, or nil when Roam isn't blocking.
    private var blockedUntil: Date?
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

    init(screenTime: ScreenTimeAccess? = nil, defaults: UserDefaults = .standard, answerLimit: Duration = .seconds(20)) {
        #if targetEnvironment(simulator)
        self.screenTime = screenTime ?? DemoScreenTime()
        #else
        self.screenTime = screenTime ?? DeviceScreenTime()
        #endif
        self.defaults = defaults
        self.answerLimit = answerLimit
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
            accessGiven()
            return true
        } catch {
            errorMessage = "Screen Time access wasn’t granted. You can try again to enable app blocking."
            return false
        }
    }

    /// iOS forgets the access status each time Roam opens and only fills it in after a request, so
    /// ask again for anyone who has blocking on and apps chosen. Nobody else is ever asked here.
    /// Call before `synchronize`, so a run that was already going keeps its blocked apps meanwhile.
    /// If that fails, starting a run or coming back to Roam tries again.
    @discardableResult
    func restoreAccess() -> Task<Void, Never>? {
        guard willAskForAccess, !isAsking else { return nil }
        isAsking = true
        mayHavePrompted = false
        restoringAccess = !hasFailed
        let limit = Task {
            try? await Task.sleep(for: answerLimit)
            if !Task.isCancelled { requestFailed() }
        }
        return Task {
            var failure: Error?
            do { try await screenTime.requestAccess() } catch { failure = error }
            limit.cancel()
            isAsking = false
            guard let failure else { return accessGiven() }
            guard !authorized else { return }
            if mayHavePrompted { mayAskAgain = false }
            requestFailed()
            // Turning blocking off keeps the prompt from returning at every launch. iOS may also report
            // other failures this way, so the message doesn't claim anyone said no.
            if case .authorizationCanceled? = failure as? FamilyControlsError {
                enabled = false
                errorMessage = Self.turnedOff
            }
        }
    }

    /// Someone who set blocking up is without access, and Roam can still ask for it by itself.
    var willAskForAccess: Bool { enabled && hasSelection && !authorized && mayAskAgain }

    private static let notBlocking = "Your apps aren’t blocked because Roam couldn’t get Screen Time access. If access comes through during this session, blocking will turn on."
    private static let turnedOff = "App blocking is now off because Roam didn’t get Screen Time access. To turn it back on, tap Set up app blocking in Roam’s Settings when you’re not in a session."

    private func accessGiven() {
        authorized = true
        restoringAccess = false
        hasFailed = false
        mayAskAgain = true
        if errorMessage == Self.notBlocking { errorMessage = nil }
        // The status change usually got here first. And with no run known yet, a signed-in runner's
        // journey may still be loading, so leave apps as they are until `synchronize`.
        if blockedUntil != runEnd { applyBlocking() }
    }

    /// iOS said no or hasn't answered in time. A late yes still turns blocking on.
    private func requestFailed() {
        guard !authorized else { return }
        hasFailed = true
        restoringAccess = false
        if let runEnd, runEnd > Date(), !toldThisRun {
            toldThisRun = true
            errorMessage = Self.notBlocking
        }
        applyBlocking()
    }

    private func accessChanged() {
        guard authorized != screenTime.isApproved else { return }
        if screenTime.isApproved { return accessGiven() }
        // Turned off in Settings. Only setting blocking up again asks for it back.
        authorized = false
        mayAskAgain = false
        applyBlocking()
    }

    func scenePhaseChanged(to phase: ScenePhase) {
        switch phase {
        case .active:
            accessChanged()
            // Closing a prompt also makes Roam active, so only a real return tries again.
            if leftRoam { restoreAccess() }
            leftRoam = false
        case .inactive:
            if isAsking, !leftRoam { mayHavePrompted = true }
        case .background:
            // It was someone leaving, not a prompt.
            if isAsking { mayHavePrompted = false }
            leftRoam = true
        @unknown default: break
        }
    }

    func stop() {
        runEnd = nil
        toldThisRun = false
        unblock()
    }

    func synchronize(until end: Date?) {
        runEnd = end
        if end != nil { restoreAccess() }
        applyBlocking()
    }

    private func applyBlocking() {
        guard enabled, hasSelection, let runEnd, runEnd > Date() else { return unblock() }
        guard authorized else {
            // Apps blocked before a relaunch stay blocked while iOS answers. Their unlock is still scheduled.
            if !restoringAccess { unblock() }
            return
        }
        do {
            try screenTime.block(selection, until: runEnd)
            blockedUntil = runEnd
            #if targetEnvironment(simulator)
            demoBlockingUntil = runEnd
            #endif
        } catch {
            unblock()
            errorMessage = "App blocking couldn’t start for this session. Your apps remain available. Try starting another session."
        }
    }

    private func unblock() {
        screenTime.unblock()
        blockedUntil = nil
        #if targetEnvironment(simulator)
        demoBlockingUntil = nil
        #endif
    }
}
