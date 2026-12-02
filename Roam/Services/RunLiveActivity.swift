import ActivityKit
import Foundation
import UIKit

struct RunActivityPresentation: Equatable {
    var runID: UUID
    var title: String
    var distance: String
    var state: RunActivityAttributes.ContentState

    @MainActor
    init(run: ActiveRun, destination: String?, strict: Bool) {
        runID = run.id
        title = run.kind == .journey ? "Toward \(destination ?? "your destination")" : "Explore run"
        distance = "\(Fmt.km(run.plannedKm, digits: 1)) virtual km"
        let returnBy = strict && !run.isPaused ? run.backgroundedAt.map {
            min($0.addingTimeInterval(AppStore.strictGrace), run.realEndDate)
        } : nil
        state = .init(startedAt: run.group == nil ? run.studyStartDate : run.startDate,
                      endsAt: run.realEndDate, returnBy: returnBy,
                      pausedAt: run.pausedAt,
                      pausedFraction: run.pausedAt.map { run.fraction(at: $0) },
                      groupEndsAt: run.group?.end,
                      progressStartedAt: run.studyStartDate, progressEndsAt: run.studyEndDate)
    }
}

/// The system animates the date-based timer; no per-second background work or server is needed.
@MainActor
final class RunLiveActivityController {
    private var revision = 0
    private var work: Task<Void, Never>?

    func synchronize(_ presentation: RunActivityPresentation?) {
        revision += 1
        let requestedRevision = revision
        let previous = work
        work = Task {
            await previous?.value
            guard requestedRevision == revision else { return }
            await reconcile(presentation)
        }
    }

    private func reconcile(_ presentation: RunActivityPresentation?) async {
        let activities = Activity<RunActivityAttributes>.activities
        guard let presentation,
              presentation.state.isPausedSolo || presentation.state.endsAt > Date() else {
            for activity in activities { await activity.end(nil, dismissalPolicy: .immediate) }
            return
        }
        let current = activities.first { $0.attributes.runID == presentation.runID }
        // Relaunches reuse the matching activity; account changes and duplicate activities are cleared.
        for activity in activities where activity.id != current?.id {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        let content = ActivityContent(state: presentation.state,
                                      staleDate: presentation.state.isPausedSolo ? nil
                                          : (presentation.state.returnBy ?? presentation.state.endsAt))
        if let current {
            if current.content.state != presentation.state { await current.update(content) }
        } else if ActivityAuthorizationInfo().areActivitiesEnabled,
                  UIApplication.shared.applicationState == .active {
            do {
                _ = try Activity.request(
                    attributes: RunActivityAttributes(runID: presentation.runID, title: presentation.title,
                                                      distance: presentation.distance),
                    content: content, pushType: nil)
            } catch {
                // A denied or unavailable Live Activity must never prevent starting a focus session.
                print("Roam: Live Activity could not start: \(error.localizedDescription)")
            }
        }
    }
}
