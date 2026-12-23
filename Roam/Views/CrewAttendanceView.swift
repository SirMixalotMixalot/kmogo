import SwiftUI

struct CrewAttendanceView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let attendance: CrewAttendance
    var userID: UUID?

    /// Before the first server response there is only a local placeholder without a time.
    private var savedLabel: String {
        attendance.capturedAt == .distantPast ? ""
            : "Saved \(attendance.capturedAt.formatted(date: .abbreviated, time: .shortened)). "
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Who studied together", systemImage: "person.3.fill").font(.headline)
            ForEach(attendance.people) { person in
                HStack(alignment: .top, spacing: 12) {
                    ProfileAvatar(name: person.username, size: 36)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(person.username + (person.id == userID ? " (you)" : "")).font(.subheadline.bold())
                        Text(person.resultLabel).font(.caption)
                            .foregroundStyle(person.status == .left ? Color.orange : Color.secondary)
                        if typeSize.isAccessibilitySize {
                            Text(Fmt.duration(person.studySeconds)).font(.subheadline.monospacedDigit())
                        }
                    }
                    Spacer(minLength: 4)
                    if !typeSize.isAccessibilitySize {
                        Text(Fmt.duration(person.studySeconds)).font(.subheadline.monospacedDigit())
                    }
                }.accessibilityElement(children: .combine)
            }
            Text("\(savedLabel)A missing final update doesn’t mean someone left. Open this session again to refresh recent results.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Same timer, personal journeys. Only your study time advances your route.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18))
    }
}
