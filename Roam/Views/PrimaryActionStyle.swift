import SwiftUI

/// The one main action on a screen: full width, heavy type and a solid fill.
/// Secondary actions keep the system bordered style, so there is only one of these at a time.
struct PrimaryActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.title3, design: .rounded, weight: .heavy))
            .multilineTextAlignment(.center)
            .foregroundStyle(isEnabled ? Color.white : Color.secondary)
            .listItemTint(isEnabled ? .white : .secondary) // Lists would otherwise tint label icons.
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(isEnabled ? AnyShapeStyle(Theme.action) : AnyShapeStyle(.quaternary),
                        in: RoundedRectangle(cornerRadius: 18))
            .contentShape(RoundedRectangle(cornerRadius: 18))
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PrimaryActionStyle {
    static var primaryAction: PrimaryActionStyle { PrimaryActionStyle() }
}

extension View {
    /// Lets a primary button fill a form or list row edge to edge.
    func primaryActionRow() -> some View {
        listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
    }
}
