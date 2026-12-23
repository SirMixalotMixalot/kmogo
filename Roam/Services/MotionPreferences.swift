import Foundation

enum MotionPreferences {
    static let avatarMotionKey = "roam.avatarMotion.enabled"
    /// Off until someone asks for it: a runner bouncing in the corner of your eye pulls attention from studying.
    static let avatarMotionDefault = false

    static func animatesAvatar(enabled: Bool, reduceMotion: Bool, paused: Bool) -> Bool {
        enabled && !reduceMotion && !paused
    }
}
