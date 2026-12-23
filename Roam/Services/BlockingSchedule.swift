import Foundation

/// The rule Roam and its monitor extension share for when the end of a schedule unblocks apps.
///
/// iOS tells the extension that a schedule ended both when its time is up and when Roam replaces it early,
/// in another process and possibly after the replacement's apps are already blocked. Every schedule gets
/// a newer name than the last, so the extension can tell a replaced one from the one that counts.
enum BlockingSchedule {
    static let prefix = "roam.focus"

    /// Names sort by age. The plain prefix, used by earlier versions of Roam, is the oldest.
    static func name(after newest: String?, now: Date = Date()) -> String {
        let last = newest.flatMap { Int($0.dropFirst(prefix.count + 1)) } ?? 0
        return prefix + String(format: ".%015ld", max(Int(now.timeIntervalSince1970 * 1000), last + 1))
    }

    /// Only an end that a newer schedule has replaced is ignored, because the newer one still unblocks.
    /// With no newer one, unblock, even if the end came early.
    static func endUnblocks(_ ended: String, scheduled: [String]) -> Bool {
        !scheduled.contains { $0 > ended }
    }
}
