import SwiftUI

/// The few moments worth feeling. Everything else stays silent on purpose.
enum HapticCue: Equatable {
    case started, paused, resumed, kilometre, completed, endedEarly, destinationSet, rideTaken, breakStarted, breakOver

    /// Played directly rather than with `sensoryFeedback`: its start and stop styles are silent
    /// on iPhone, and these also need to work while a run covers the rest of the app.
    @MainActor func play() {
        guard HapticPreferences.isEnabled else { return }
        switch self {
        case .started, .resumed: UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        case .paused, .endedEarly: UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        case .kilometre: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .rideTaken: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .destinationSet: UISelectionFeedbackGenerator().selectionChanged()
        case .completed: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .breakStarted, .breakOver: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }
}

enum HapticPreferences {
    static let enabledKey = "roam.haptics.enabled"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
}

/// The parts of the app's state that haptics react to.
struct HapticMoment: Equatable {
    var account: UUID?
    var runID: UUID?
    var isPaused = false
    var breakJustStarted = false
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
            // A scheduled break starts by itself, so it needs a cue that's hard to miss. Opening Roam
            // long afterwards doesn't, because the notification already said so.
            if new.isPaused != old.isPaused { return !new.isPaused ? .resumed : new.breakJustStarted ? .breakStarted : .paused }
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
                     breakJustStarted: state.activeRun.map {
                         $0.isOnScheduledBreak && clock().timeIntervalSince($0.pausedAt ?? .distantPast) < 5
                     } == true,
                     legID: state.currentLeg?.id, rides: state.transits.count, finishedRunID: finishedRunID,
                     finishedCompleted: finishedRunID.flatMap(run(id:))?.completed == true)
    }
}

extension View {
    func journeyHaptics(_ moment: HapticMoment) -> some View {
        onChange(of: moment) { old, new in HapticMoment.cue(from: old, to: new)?.play() }
    }
}
