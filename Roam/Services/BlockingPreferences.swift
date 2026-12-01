import Foundation

enum BlockingPreferences {
    static let enabledKey = "blocking.enabled"

    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        // A missing preference means the new default; an explicit opt-out remains an opt-out.
        defaults.object(forKey: enabledKey) as? Bool ?? true
    }
}
