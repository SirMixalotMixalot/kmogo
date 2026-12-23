import Foundation

enum BlockingPreferences {
    static let enabledKey = "blocking.enabled"

    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        // A missing preference means the new default; an explicit opt-out remains an opt-out.
        defaults.object(forKey: enabledKey) as? Bool ?? true
    }

    /// The first solo Start offers setup once, and never to someone who has turned blocking off.
    static let setupOfferedKey = "blocking.setupOffered"
    enum StartTap { case start, offerSetup, ignore }
    /// The offer takes a moment to appear, and a second tap in that time mustn't start the run.
    static func startTap(enabled: Bool, isSetUp: Bool, alreadyOffered: Bool, offering: Bool = false) -> StartTap {
        if offering { return .ignore }
        return enabled && !isSetUp && !alreadyOffered ? .offerSetup : .start
    }
}
