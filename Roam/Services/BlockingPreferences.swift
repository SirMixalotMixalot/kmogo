import Foundation

enum BlockingPreferences {
    static let enabledKey = "blocking.enabled"

    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        // A missing preference means the new default; an explicit opt-out remains an opt-out.
        defaults.object(forKey: enabledKey) as? Bool ?? true
    }

    /// The first solo Start offers setup once, and never to someone who has turned blocking off.
    static let setupOfferedKey = "blocking.setupOffered"
    static func offersSetup(enabled: Bool, isSetUp: Bool, alreadyOffered: Bool) -> Bool {
        enabled && !isSetUp && !alreadyOffered
    }
}
