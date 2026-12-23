import SwiftUI

struct PomodoroOptions: View {
    @AppStorage(PomodoroPreferences.enabledKey) private var enabled = false
    @AppStorage(PomodoroPreferences.workKey) private var work = 25
    @AppStorage(PomodoroPreferences.breakKey) private var rest = 5
    /// Study time planned for this run.
    let duration: TimeInterval

    private var plan: Pomodoro { Pomodoro(workMinutes: work, breakMinutes: rest) }

    private var summary: String {
        let breaks = plan.breaks(in: duration)
        guard breaks > 0 else { return "This run fits in one study block, so it has no breaks." }
        let total = duration + Double(breaks) * plan.rest
        return "\(breaks + 1) study blocks, \(breaks) \(breaks == 1 ? "break" : "breaks") · about \(Fmt.duration(total)) in all. Breaks don’t count as study time."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $enabled) {
                Label("Pomodoro breaks", systemImage: "timer").font(.headline)
            }
            if enabled {
                Stepper("Study \(work) min", value: $work, in: Pomodoro.workRange, step: Pomodoro.step)
                Stepper("Break \(rest) min", value: $rest, in: Pomodoro.breakRange, step: Pomodoro.step)
                Text(summary).font(.caption).foregroundStyle(.secondary)
                Text("For solo runs. Group runs share one timer.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
    }
}
