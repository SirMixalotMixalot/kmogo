import Foundation

/// Study blocks separated by breaks, for solo runs. Lengths are the person's choice;
/// 25 and 5 are only the usual starting point.
struct Pomodoro: Codable, Hashable {
    var workMinutes = 25
    var breakMinutes = 5

    static let workRange = 10...90
    static let breakRange = 5...30
    static let step = 5

    var work: TimeInterval { Double(workMinutes) * 60 }
    var rest: TimeInterval { Double(breakMinutes) * 60 }
    var label: String { "\(workMinutes)/\(breakMinutes)" }

    /// A block needs at least a minute of studying after it to be worth a break.
    func breaks(in duration: TimeInterval) -> Int {
        max(0, Int(((duration - 60) / work).rounded(.up)) - 1)
    }
}

enum PomodoroPreferences {
    static let enabledKey = "roam.pomodoro.enabled"
    static let workKey = "roam.pomodoro.work"
    static let breakKey = "roam.pomodoro.break"
}

extension ActiveRun {
    var plannedBreaks: Int { group == nil ? pomodoro?.breaks(in: duration) ?? 0 : 0 }

    /// When the current study block ends. Breaks are counted rather than worked out from the clock,
    /// so a relaunch long after the block ended still gives the break, and credits nothing past it.
    var nextBreakDate: Date? {
        let taken = breaksTaken ?? 0
        guard let pomodoro, !isPaused, taken < plannedBreaks else { return nil }
        return startDate.addingTimeInterval(Double(taken + 1) * pomodoro.work / max(warp, 1) + totalPausedDuration)
    }

    /// Study time left in the block when a pause is close enough to its end to be its break.
    static let earlyBreak: TimeInterval = 60

    /// Pausing in a block's last minute starts its break, so resuming doesn't lead straight into another.
    func isDueForBreak(at now: Date) -> Bool {
        studyUntilBreak(at: now).map { $0 <= Self.earlyBreak } ?? false
    }

    /// Study time left in this block, or nil when no break follows it.
    func studyUntilBreak(at now: Date) -> TimeInterval? {
        guard let pomodoro, nextBreakDate != nil else { return nil }
        return max(0, Double((breaksTaken ?? 0) + 1) * pomodoro.work - elapsed(at: now))
    }

    /// On the break between two blocks, rather than one the person chose to take.
    var isOnScheduledBreak: Bool { isPaused && breakIsScheduled == true }
}
