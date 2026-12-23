import ActivityKit
import SwiftUI
import WidgetKit

@main
struct RoamWidgets: WidgetBundle {
    var body: some Widget { RoamRunLiveActivity() }
}

// The app's dark appearance, since a Live Activity always sits on black.
private let trailOrange = Color(red: 1, green: 0.42, blue: 0.17)
private let accentText = Color(red: 1, green: 0.58, blue: 0.40)
private let successText = Color(red: 0.48, green: 0.83, blue: 0.61)

struct RoamRunLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RunActivityAttributes.self) { context in
            Group {
                if let outcome = context.state.displayedOutcome(isStale: context.isStale) {
                    RunActivityFinishView(outcome: outcome, isGroup: context.state.groupEndsAt != nil,
                                          summary: context.state.finalSummary)
                } else {
                    runningCard(context)
                }
            }
            .padding(16)
            .activityBackgroundTint(Color(red: 0.05, green: 0.06, blue: 0.09))
            .activitySystemActionForegroundColor(.white)
            .foregroundStyle(.white)
            .widgetURL(URL(string: "roam://run"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Roam", systemImage: symbol(context)).foregroundStyle(accent(context))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let outcome = context.state.displayedOutcome(isStale: context.isStale) {
                        Text(outcome.compactTitle).font(.headline).foregroundStyle(accent(context))
                    } else {
                        countdown(context.state).font(.title3.bold()).frame(width: 130, alignment: .trailing)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let outcome = context.state.displayedOutcome(isStale: context.isStale) {
                        RunActivityFinishView(outcome: outcome, isGroup: context.state.groupEndsAt != nil,
                                              summary: context.state.finalSummary, showsIcon: false)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(context.state.returnBy == nil ? context.attributes.title : "Return to Roam")
                                .font(.headline).lineLimit(1)
                            Text(status(context)).font(.caption).foregroundStyle(.secondary)
                            progress(context).tint(trailOrange)
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: symbol(context)).foregroundStyle(accent(context))
            } compactTrailing: {
                if let outcome = context.state.displayedOutcome(isStale: context.isStale) {
                    Text(outcome.compactTitle).font(.caption.bold()).foregroundStyle(accent(context))
                } else {
                    countdown(context.state).font(.caption.monospacedDigit()).frame(width: 64)
                }
            } minimal: {
                Image(systemName: symbol(context, minimal: true)).foregroundStyle(accent(context))
            }
            .widgetURL(URL(string: "roam://run"))
            .keylineTint(accent(context))
        }
    }

    private func symbol(_ context: ActivityViewContext<RunActivityAttributes>, minimal: Bool = false) -> String {
        if let outcome = context.state.displayedOutcome(isStale: context.isStale) { return outcome.symbol }
        let onBreak = context.isStale && context.state.returnBy == nil && context.state.breakStartsAt != nil
        return context.state.isPaused || onBreak ? "pause.fill" : (minimal ? "timer" : "figure.run")
    }

    private func accent(_ context: ActivityViewContext<RunActivityAttributes>) -> Color {
        context.state.displayedOutcome(isStale: context.isStale) == .completed ? successText : accentText
    }

    private func runningCard(_ context: ActivityViewContext<RunActivityAttributes>) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Roam session", systemImage: "figure.run").font(.headline)
                Spacer()
                Text(context.attributes.distance).font(.caption)
            }
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(context.state.returnBy == nil ? context.attributes.title : "Return to Roam")
                        .font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(status(context)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                countdown(context.state)
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .frame(width: 150, alignment: .trailing)
            }
            progress(context).tint(trailOrange)
        }
    }

    private func countdown(_ state: RunActivityAttributes.ContentState) -> some View {
        Text(timerInterval: state.countdown, pauseTime: state.countdownPauseTime,
             countsDown: true, showsHours: true)
            .monospacedDigit().multilineTextAlignment(.trailing)
            .minimumScaleFactor(0.7).lineLimit(1)
    }

    @ViewBuilder
    private func progress(_ context: ActivityViewContext<RunActivityAttributes>) -> some View {
        if let fraction = context.state.heldFraction(isStale: context.isStale) {
            ProgressView(value: fraction)
        } else {
            ProgressView(timerInterval: context.state.progressInterval, countsDown: false)
        }
    }

    private func status(_ context: ActivityViewContext<RunActivityAttributes>) -> String {
        if context.state.isPaused {
            if context.state.groupEndsAt != nil {
                return context.isStale ? "Group finished · open Roam" : "Paused · group ends in"
            }
            guard let breakEnd = context.state.breakEndsAt else { return "Paused · open Roam to resume" }
            return context.isStale ? "Break’s over · open Roam to resume"
                : "Break until \(breakEnd.formatted(date: .omitted, time: .shortened))"
        }
        if context.state.returnBy != nil {
            return context.isStale ? "Open Roam to check your session" : "Strict mode · return within"
        }
        if context.state.breakStartsAt != nil {
            return context.isStale ? "Break time · open Roam to resume after" : "Until your next break"
        }
        return context.isStale ? "Timer finished · open Roam"
            : (context.state.groupEndsAt == nil ? "Study time remaining" : "Group session remaining")
    }
}
