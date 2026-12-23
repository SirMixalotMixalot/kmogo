import SwiftUI

/// The goal on the run screen, or a way to add one when the prompt was skipped.
struct RunGoalRow: View {
    let goal: String?
    let onEdit: () -> Void

    var body: some View {
        if let goal {
            Button(action: onEdit) {
                HStack(spacing: 8) {
                    Label(goal, systemImage: "target").lineLimit(3).multilineTextAlignment(.leading)
                    Image(systemName: "pencil").foregroundStyle(Theme.accent)
                }
                .font(.subheadline)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Goal: \(goal)")
            .accessibilityHint("Edit your goal")
        } else {
            Button(action: onEdit) { Label("Add goal", systemImage: "target") }.buttonStyle(.smallAction)
        }
    }
}

/// Adds, changes or removes the goal of the session in progress. The timer keeps going.
struct RunGoalEditor: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let runID: UUID
    private let original: String?
    @State private var goal: String

    init(runID: UUID, goal: String?) {
        self.runID = runID
        original = goal
        _goal = State(initialValue: goal ?? "")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    StudyGoalInput(text: $goal)
                    Button("Save goal") { save(goal) }
                        .buttonStyle(.primaryAction)
                        .disabled(StudyGoal.normalized(goal) == nil || StudyGoal.normalized(goal) == original)
                    if original != nil {
                        Button("Remove goal", role: .destructive) { save(nil) }.buttonStyle(.secondaryAction)
                    }
                }
                .padding(24)
            }
            .roamPage()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(original == nil ? "Add goal" : "Edit goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        // A swipe must not throw away something typed.
        .interactiveDismissDisabled(StudyGoal.normalized(goal) != original)
        .presentationDetents([.medium, .large])
    }

    private func save(_ text: String?) {
        store.setActiveStudyGoal(text, for: runID)
        dismiss()
    }
}
