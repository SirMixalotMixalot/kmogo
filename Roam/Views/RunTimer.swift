import SwiftUI

/// What the run screen counts down to. The next thing to happen is the big number, and
/// anything else is smaller and says what it is.
struct RunClock: Equatable {
    var heading: String?
    var symbol = "timer"
    /// Nil once a break has run out.
    var time: TimeInterval?
    var caption: String
    var detail: String?

    init(run: ActiveRun, now: Date) {
        let left = "\(Fmt.clock(run.remaining(at: now))) \(run.group == nil ? "of study time left" : "until the group finishes")"
        if let breakEnd = run.breakEndsAt {
            let rest = breakEnd.timeIntervalSince(now)
            heading = run.isOnScheduledBreak ? "Break \(run.breaksTaken ?? 1) of \(run.plannedBreaks)" : "Break"
            symbol = rest > 0 ? "cup.and.saucer.fill" : "bell.fill"
            time = rest > 0 ? rest : nil
            caption = rest > 0 ? "of your break left" : "Tap Resume when you’re ready to study."
            detail = left
        } else if let untilBreak = run.studyUntilBreak(at: now) {
            heading = "Study block \((run.breaksTaken ?? 0) + 1) of \(run.plannedBreaks + 1)"
            time = untilBreak
            caption = "until your break"
            detail = left
        } else {
            if run.plannedBreaks > 0 { heading = "Last study block" }
            time = run.remaining(at: now)
            caption = run.group == nil ? "of study time left" : "until the group finishes"
        }
    }
}

struct RunTimer: View {
    let run: ActiveRun
    let now: Date
    var showsWarp = false

    var body: some View {
        let clock = RunClock(run: run, now: now)
        VStack(spacing: 2) {
            if let heading = clock.heading {
                Label(heading, systemImage: clock.symbol)
                    .font(.subheadline.bold())
            }
            Group {
                if let time = clock.time {
                    Text(Fmt.clock(time))
                        .font(.system(size: 60, weight: .heavy, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText(countsDown: true))
                } else {
                    Text("Break’s over").font(.system(size: 40, weight: .heavy, design: .rounded))
                }
            }
            .lineLimit(1).minimumScaleFactor(0.5)
            HStack(spacing: 6) {
                Text(clock.caption)
                if run.warp > 1, showsWarp {
                    Text("⏩ \(Int(run.warp))× warp").font(.caption.bold()).foregroundStyle(Theme.accent)
                }
            }
            .font(.subheadline).foregroundStyle(.secondary)
            if let detail = clock.detail {
                Text(detail).font(.subheadline.weight(.semibold)).monospacedDigit().padding(.top, 4)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}
