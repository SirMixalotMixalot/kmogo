import UIKit

/// Tells a locked phone apart from switching to another app.
///
/// iOS makes protected files unavailable shortly after the phone locks, usually about ten seconds, and
/// only when it has a passcode. So "locked" is certain, while no answer means Roam can't tell and the
/// ordinary minute applies: with no passcode, or one that isn't asked for right away. Roam needs a little
/// background time to be awake when it happens, and can't see a phone unlocked into another app later.
@MainActor
final class PhoneLockWatcher {
    /// iOS allows roughly thirty seconds in the background.
    static let window = 25

    private var check: Task<Void, Never>?
    private var background = UIBackgroundTaskIdentifier.invalid

    func start(onLock: @escaping @MainActor () -> Void) {
        stop()
        background = UIApplication.shared.beginBackgroundTask(withName: "Phone lock check") { [weak self] in self?.stop() }
        guard background != .invalid else { return }
        check = Task { [weak self] in
            if await Self.locks(isLocked: { !UIApplication.shared.isProtectedDataAvailable }) {
                onLock()
                // Lets the Live Activity drop its return deadline before Roam is suspended.
                try? await Task.sleep(for: .seconds(2))
            }
            if !Task.isCancelled { self?.stop() }
        }
    }

    func stop() {
        check?.cancel()
        check = nil
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    /// Checks once a second until the phone locks, the time is up, or someone comes back.
    static func locks(isLocked: () -> Bool, checks: Int = window, every interval: Duration = .seconds(1)) async -> Bool {
        for _ in 0..<checks {
            guard !Task.isCancelled else { return false }
            if isLocked() { return true }
            try? await Task.sleep(for: interval)
        }
        return false
    }
}
