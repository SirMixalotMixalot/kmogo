import ActivityKit
import SwiftUI
import WidgetKit

@main
struct RoamWidgets: WidgetBundle {
    var body: some Widget { RoamRunLiveActivity() }
}

private let roamOrange = Color(red: 1, green: 0.42, blue: 0.17)

struct RoamRunLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RunActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Roam focus", systemImage: "figure.run").font(.headline)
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
                ProgressView(timerInterval: context.state.startedAt...context.state.endsAt, countsDown: false)
                    .tint(roamOrange)
            }
            .padding(16)
            .activityBackgroundTint(Color(red: 0.05, green: 0.06, blue: 0.09))
            .activitySystemActionForegroundColor(.white)
            .foregroundStyle(.white)
            .widgetURL(URL(string: "roam://run"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Roam", systemImage: "figure.run").foregroundStyle(roamOrange)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    countdown(context.state).font(.title3.bold()).frame(width: 130, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(context.state.returnBy == nil ? context.attributes.title : "Return to Roam")
                            .font(.headline).lineLimit(1)
                        Text(status(context)).font(.caption).foregroundStyle(.secondary)
                        ProgressView(timerInterval: context.state.startedAt...context.state.endsAt, countsDown: false)
                            .tint(roamOrange)
                    }
                }
            } compactLeading: {
                Image(systemName: "figure.run").foregroundStyle(roamOrange)
            } compactTrailing: {
                countdown(context.state).font(.caption.monospacedDigit()).frame(width: 64)
            } minimal: {
                Image(systemName: "timer").foregroundStyle(roamOrange)
            }
            .widgetURL(URL(string: "roam://run"))
            .keylineTint(roamOrange)
        }
    }

    private func countdown(_ state: RunActivityAttributes.ContentState) -> some View {
        Text(timerInterval: state.countdown, countsDown: true, showsHours: true)
            .monospacedDigit().multilineTextAlignment(.trailing)
            .minimumScaleFactor(0.7).lineLimit(1)
    }

    private func status(_ context: ActivityViewContext<RunActivityAttributes>) -> String {
        if context.state.returnBy != nil {
            return context.isStale ? "Open Roam to check your run" : "Strict mode · return within"
        }
        return context.isStale ? "Timer finished · open Roam" : "Focus time remaining"
    }
}
