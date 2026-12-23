import SwiftUI

struct StudyGoalInput: View {
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Study goal (optional)").font(.headline)
            TextField("What will you work on?", text: $text, axis: .vertical)
                .lineLimit(1...3)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .submitLabel(.done)
                .onSubmit { focused = false }
                .accessibilityLabel("Study goal")
                .onChange(of: text) { _, value in
                    if value.count > StudyGoal.characterLimit {
                        text = String(value.prefix(StudyGoal.characterLimit))
                    }
                }
            Text("For example, finish questions 1–3. Your goal stays private on this device.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focused = false }
            }
        }
    }
}

struct StudyGoalPrompt: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let runID: UUID
    @State private var goal = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                StudyGoalPromptContent(goal: $goal, onFinish: finish).padding(24)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("A little intention")
            .navigationBarTitleDisplayMode(.inline)
        }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }

    private func finish(_ text: String?) {
        store.setActiveStudyGoal(text, for: runID)
        dismiss()
    }
}

struct StudyGoalPromptContent: View {
    @Binding var goal: String
    var onFinish: (String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Label("You’re on your way", systemImage: "figure.run").font(.title2.bold())
            Text("Want to set a goal for this session?").font(.headline)
            StudyGoalInput(text: $goal)
            Button { onFinish(goal) } label: {
                Text("Save goal").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
            }.buttonStyle(.borderedProminent).disabled(StudyGoal.normalized(goal) == nil)
            Button("Skip for now") { onFinish(nil) }.frame(maxWidth: .infinity, minHeight: 44)
            Text("Your timer is running. This is optional; your study time counts either way.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
