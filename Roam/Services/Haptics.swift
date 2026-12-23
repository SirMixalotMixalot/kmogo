import SwiftUI

/// The few moments worth feeling. Everything else stays silent on purpose.
enum HapticCue: Equatable {
    case started, paused, resumed, kilometre, completed, endedEarly, destinationSet, rideTaken, breakOver

    var feedback: SensoryFeedback {
        switch self {
        case .started, .resumed: .start
        case .paused, .endedEarly: .stop
        case .kilometre: .impact(weight: .medium)
        case .completed: .success
        case .destinationSet: .selection
        case .rideTaken: .impact(weight: .light)
        case .breakOver: .warning
        }
    }
}

enum HapticPreferences {
    static let enabledKey = "roam.haptics.enabled"
}

/// The parts of the app's state that haptics react to.
struct HapticMoment: Equatable {
    var account: UUID?
    var runID: UUID?
    var isPaused = false
    var legID: UUID?
    var rides = 0
    var finishedRunID: UUID?
    var finishedCompleted = false

    /// The single cue for a change, or nil when nothing the person did deserves one.
    static func cue(from old: HapticMoment, to new: HapticMoment) -> HapticCue? {
        // Loading another account's journey isn't an action.
        guard old.account == new.account else { return nil }
        if let finished = new.finishedRunID, finished != old.finishedRunID, old.runID != nil {
            return new.finishedCompleted ? .completed : .endedEarly
        }
        if let run = new.runID {
            if run != old.runID { return .started }
            if new.isPaused != old.isPaused { return new.isPaused ? .paused : .resumed }
            return nil
        }
        if new.rides > old.rides { return .rideTaken }
        if let leg = new.legID, leg != old.legID, old.runID == nil { return .destinationSet }
        return nil
    }
}

extension AppStore {
    var hapticMoment: HapticMoment {
        HapticMoment(account: accountID, runID: state.activeRun?.id, isPaused: state.activeRun?.isPaused == true,
                     legID: state.currentLeg?.id, rides: state.transits.count, finishedRunID: finishedRunID,
                     finishedCompleted: finishedRunID.flatMap(run(id:))?.completed == true)
    }
}

private struct JourneyHaptics: ViewModifier {
    @AppStorage(HapticPreferences.enabledKey) private var enabled = true
    let moment: HapticMoment

    func body(content: Content) -> some View {
        content.sensoryFeedback(trigger: moment) { old, new in
            enabled ? HapticMoment.cue(from: old, to: new)?.feedback : nil
        }
    }
}

private struct KilometreHaptics: ViewModifier {
    @AppStorage(HapticPreferences.enabledKey) private var enabled = true
    let kilometre: Int

    func body(content: Content) -> some View {
        content.sensoryFeedback(trigger: kilometre) { old, new in
            // The first reading (from -1) only finds out where the run already is.
            enabled && old >= 0 && new > old ? HapticCue.kilometre.feedback : nil
        }
    }
}

/// iOS hides notifications while Roam is open, so a finished break is felt instead.
private struct BreakOverHaptics: ViewModifier {
    @AppStorage(HapticPreferences.enabledKey) private var enabled = true
    let isOver: Bool

    func body(content: Content) -> some View {
        content.sensoryFeedback(trigger: isOver) { _, over in enabled && over ? HapticCue.breakOver.feedback : nil }
    }
}

extension View {
    func breakOverHaptics(_ isOver: Bool) -> some View { modifier(BreakOverHaptics(isOver: isOver)) }
    func journeyHaptics(_ moment: HapticMoment) -> some View { modifier(JourneyHaptics(moment: moment)) }
    func kilometreHaptics(_ kilometre: Int) -> some View { modifier(KilometreHaptics(kilometre: kilometre)) }
}
