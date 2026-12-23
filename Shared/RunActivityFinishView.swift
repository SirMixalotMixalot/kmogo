import SwiftUI

/// Shared by the Lock Screen, expanded Island and simulator render checks.
/// Completion replaces the timer and progress, rather than decorating 00:00.
struct RunActivityFinishView: View {
    let outcome: RunActivityOutcome
    var isGroup = false
    var summary: String?
    var showsIcon = true

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            if showsIcon {
                Image(systemName: outcome.symbol)
                    .font(.system(size: 42, weight: .semibold))
                    .foregroundStyle(outcome == .completed ? Color(red: 0.48, green: 0.83, blue: 0.61) : .secondary)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(outcome.title(isGroup: isGroup))
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                    .lineLimit(2)
                Text(outcome.message).font(.subheadline)
                Text(summary ?? "Tap to see your recap")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}
