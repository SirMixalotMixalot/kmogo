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
        var returnBy = strict && !run.isPaused && run.lockedAt == nil ? run.backgroundedAt.map {
            min($0.addingTimeInterval(AppStore.strictGrace), run.realEndDate)
        } : nil
        // A break that starts first makes leaving fine.
        if let deadline = returnBy, let breakStart = run.nextBreakDate, breakStart <= deadline { returnBy = nil }
        state = .init(startedAt: run.group == nil ? run.studyStartDate : run.startDate,
                      endsAt: run.realEndDate, returnBy: returnBy,
                      pausedAt: run.pausedAt,
                      pausedFraction: run.pausedAt.map { run.fraction(at: $0) },
                      breakEndsAt: run.breakEndsAt,
                      breakStartsAt: run.nextBreakDate,
                      groupEndsAt: run.group?.end,
                      progressStartedAt: run.studyStartDate, progressEndsAt: run.studyEndDate)
    }
}

struct RunActivityCompletion: Equatable {
    static let visibilityDuration: TimeInterval = 5 * 60
    var runID: UUID
    var state: RunActivityAttributes.ContentState
    var dismissAt: Date

    init(run: ActiveRun, record: RunRecord, endedAt: Date) {
        runID = run.id
        state = .init(startedAt: run.startDate, endsAt: run.realEndDate, groupEndsAt: run.group?.end,
                      outcome: record.completed ? .completed : .endedEarly,
                      finalSummary: "\(Fmt.duration(record.duration)) logged · \(Fmt.km(record.distanceKm)) virtual km")
        // RunRecord.endDate represents logged study duration (excluding breaks /
        // time warp), so it cannot be used as the wall-clock dismissal anchor.
        dismissAt = endedAt.addingTimeInterval(Self.visibilityDuration)
    }
}

/// The system animates the date-based timer; no per-second background work or server is needed.
@MainActor
final class RunLiveActivityController {
    private var revision = 0
    private var work: Task<Void, Never>?
    private var retainedFinish: Activity<RunActivityAttributes>?

    func synchronize(_ presentation: RunActivityPresentation?, completion: RunActivityCompletion? = nil) {
        revision += 1
        let requestedRevision = revision
        let previous = work
        work = Task {
            await previous?.value
            guard requestedRevision == revision else { return }
            await reconcile(presentation, completion: completion)
        }
    }

    private func reconcile(_ presentation: RunActivityPresentation?, completion: RunActivityCompletion?) async {
        var activities = Activity<RunActivityAttributes>.activities
        if let retainedFinish, retainedFinish.activityState != .dismissed,
           !activities.contains(where: { $0.id == retainedFinish.id }) {
            activities.append(retainedFinish)
        }
        guard let presentation,
              presentation.state.isPausedSolo || presentation.state.breakStartsAt != nil
                || presentation.state.endsAt > Date() else {
            for activity in activities {
                if let completion, completion.runID == activity.attributes.runID,
                   completion.state.outcome == .completed {
                    let final = ActivityContent(state: completion.state, staleDate: nil)
                    if activity.activityState != .ended || activity.content.state != completion.state {
                        await activity.end(final, dismissalPolicy: .after(completion.dismissAt))
                    }
                    retainedFinish = activity
                } else {
                    await activity.end(nil, dismissalPolicy: .immediate)
                    if retainedFinish?.id == activity.id { retainedFinish = nil }
                }
            }
            return
        }
        let current = activities.first { $0.attributes.runID == presentation.runID }
        // Relaunches reuse the matching activity; account changes and duplicate activities are cleared.
        for activity in activities where activity.id != current?.id {
            await activity.end(nil, dismissalPolicy: .immediate)
            if retainedFinish?.id == activity.id { retainedFinish = nil }
        }
        let content = ActivityContent(state: presentation.state, staleDate: presentation.state.staleDate)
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
