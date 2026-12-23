import SwiftUI

/// The system stepper, except when the iPhone app runs on a Mac.
/// There SwiftUI's `Stepper` keeps building itself until the stack runs out, which crashes the app
/// (seen on macOS 26.6.2), so the Mac gets plain minus and plus buttons. Use this instead of `Stepper`.
struct SafeStepper<Label: View, Value: Strideable>: View {
    @Binding var value: Value
    let bounds: ClosedRange<Value>
    let step: Value.Stride
    var usesButtons = ProcessInfo.processInfo.isiOSAppOnMac
    @ViewBuilder let label: Label

    var body: some View {
        if usesButtons {
            HStack(spacing: 8) {
                label.frame(maxWidth: .infinity, alignment: .leading)
                button("Decrease", systemImage: "minus", by: -step).disabled(value <= bounds.lowerBound)
                button("Increase", systemImage: "plus", by: step).disabled(value >= bounds.upperBound)
            }
        } else {
            Stepper(value: $value, in: bounds, step: step) { label }
        }
    }

    // Its own style, so each button in a form row takes its own clicks.
    private func button(_ title: String, systemImage: String, by change: Value.Stride) -> some View {
        Button { value = Self.stepped(value, by: change, in: bounds) } label: {
            Image(systemName: systemImage).frame(width: 20, height: 20)
        }
        .buttonStyle(.smallAction)
        .accessibilityLabel(title)
    }

    static func stepped(_ value: Value, by change: Value.Stride, in bounds: ClosedRange<Value>) -> Value {
        min(max(value.advanced(by: change), bounds.lowerBound), bounds.upperBound)
    }
}
