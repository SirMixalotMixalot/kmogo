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
                    // Return adds a line break to a growing field, so treat it as Done.
                    if let entered = StudyGoal.submitted(value) {
                        text = entered
                        focused = false
                    } else if value.count > StudyGoal.characterLimit {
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
                StudyGoalPromptContent(goal: $goal, lastGoal: store.goalToContinue, onFinish: finish).padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { dismissKeyboard() }
            }
            .background { Color.clear.contentShape(Rectangle()).onTapGesture { dismissKeyboard() } }
            // A swipe or outside tap must not throw away a goal that's being typed.
            .interactiveDismissDisabled(StudyGoal.normalized(goal) != nil)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("A little intention")
            .navigationBarTitleDisplayMode(.inline)
        }.presentationDetents([store.goalToContinue == nil ? .medium : .fraction(0.7), .large]) // Keeps Skip in view.
            .presentationDragIndicator(.visible)
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func finish(_ text: String?) {
        store.setActiveStudyGoal(text, for: runID)
        dismiss()
    }
}

struct StudyGoalPromptContent: View {
    @Binding var goal: String
    var lastGoal: String?
    var onFinish: (String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Label("You’re on your way", systemImage: "figure.run").font(.title2.bold())
            Text("Want to set a goal for this session?").font(.headline)
            if let lastGoal {
                Button { onFinish(lastGoal) } label: {
                    Label("Continue: \(lastGoal)", systemImage: "arrow.clockwise").lineLimit(3)
                        .multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                }
                .buttonStyle(.bordered).tint(.primary)
                .accessibilityHint("Sets your last goal for this session and closes this sheet")
            }
            StudyGoalInput(text: $goal)
            Button { onFinish(goal) } label: {
                Text("Save goal")
            }.buttonStyle(.primaryAction).disabled(StudyGoal.normalized(goal) == nil)
            Button("Skip for now") { onFinish(nil) }.frame(maxWidth: .infinity, minHeight: 44)
            Text("Your timer is running. This is optional; your study time counts either way.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
