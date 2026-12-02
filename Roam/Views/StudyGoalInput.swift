import SwiftUI

struct StudyGoalInput: View {
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Study goal (optional)").font(.headline)
            TextField("What will you work on?", text: $text, axis: .vertical)
                .lineLimit(1...3)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Study goal")
                .onChange(of: text) { _, value in
                    if value.count > StudyGoal.characterLimit {
                        text = String(value.prefix(StudyGoal.characterLimit))
                    }
                }
            Text("For example, finish questions 1–3. Your goal stays private on this device.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
