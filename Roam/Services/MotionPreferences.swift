import Foundation

enum MotionPreferences {
    static let avatarMotionKey = "roam.avatarMotion.enabled"

    static func animatesAvatar(enabled: Bool, reduceMotion: Bool, paused: Bool) -> Bool {
        enabled && !reduceMotion && !paused
    }
}
