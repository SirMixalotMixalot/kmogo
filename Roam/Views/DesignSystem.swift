import SwiftUI

// One look for the whole app. Screens pick a role from here instead of a number or a colour,
// so two buttons that do the same kind of job can't drift apart again.

enum Theme {
    /// The trail: route lines, progress bars, charts and the runner's ring. Too light to sit behind or be text.
    static let orange = Color(uiColor: uiOrange)
    static let uiOrange = UIColor(red: 1.0, green: 0.42, blue: 0.17, alpha: 1)
    /// Filled buttons and selected choices. White text on it meets the 4.5:1 contrast guideline.
    static let action = Color(uiColor: uiAction)
    static let uiAction = UIColor(red: 0.80, green: 0.26, blue: 0.03, alpha: 1)
    /// Tappable text and icons, and the app's tint.
    static let accent = Color(uiColor: uiAccent)
    static let uiAccent = dynamic(light: 0xB23A07, dark: 0xFF9466)
    /// Behind accent text: secondary buttons and gentle highlights.
    static let accentSoft = Color(uiColor: uiAccentSoft)
    static let uiAccentSoft = dynamic(light: 0xFBE4D8, dark: 0x43261A)
    /// Other people, so they're never mistaken for you.
    static let friend = Color(uiColor: dynamic(light: 0x1F6F78, dark: 0x6EC5CE))
    /// White map pins need the darker friend colour in both appearances.
    static let friendPin = Color(uiColor: rgb(0x1F6F78))
    /// The road still ahead.
    static let ahead = Color(uiColor: dynamic(light: 0x6B625B, dark: 0xD6CCC2))
    /// Its white-flag pin needs the darker colour in both appearances.
    static let aheadPin = Color(uiColor: rgb(0x6B625B))
    static let success = Color(uiColor: dynamic(light: 0x256B42, dark: 0x7BD39B))
    static let danger = Color(uiColor: dynamic(light: 0xB3261E, dark: 0xFF8A80))
    static let coin = Color(uiColor: dynamic(light: 0xB07400, dark: 0xFFC94D))

    /// Behind every screen: warm paper in light mode, the system's black in dark mode.
    static let page = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .systemGroupedBackground : rgb(0xFAF5EF) })
    /// Cards and floating panels, the same as a list's rows.
    static let card = Color(uiColor: .secondarySystemGroupedBackground)

    static let night = Color(red: 0.05, green: 0.06, blue: 0.09)
    static let dusk = Color(red: 0.13, green: 0.10, blue: 0.20)

    private static func rgb(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    private static func dynamic(light: UInt32, dark: UInt32) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? rgb(dark) : rgb(light) }
    }
}

enum Radius {
    /// Every full-width button: a capsule at its usual height, still tidy when large text wraps.
    static let control: CGFloat = 28
    /// Cards, maps and floating panels.
    static let surface: CGFloat = 24
    /// Things inside a card: choices, thumbnails, icon tiles.
    static let inset: CGFloat = 12
}

extension Shape where Self == RoundedRectangle {
    static var control: RoundedRectangle { RoundedRectangle(cornerRadius: Radius.control, style: .continuous) }
    static var surface: RoundedRectangle { RoundedRectangle(cornerRadius: Radius.surface, style: .continuous) }
    static var inset: RoundedRectangle { RoundedRectangle(cornerRadius: Radius.inset, style: .continuous) }
}

// MARK: - Surfaces

extension View {
    func card(padding: CGFloat = 16, fill: Color = Theme.card) -> some View {
        self.padding(padding).frame(maxWidth: .infinity, alignment: .leading).background(fill, in: .surface)
    }

    /// A card floating over a map. Solid, so the map's colours don't bleed into the text.
    func mapPanel(padding: CGFloat = 16) -> some View {
        self.padding(padding).background { RoundedRectangle.surface.fill(Theme.card).shadow(color: .black.opacity(0.14), radius: 12, y: 4) }
    }

    /// The shared page colour, behind scroll views, lists and forms alike.
    func roamPage() -> some View {
        scrollContentBackground(.hidden).background(Theme.page.ignoresSafeArea())
    }

    func sectionTitle() -> some View {
        font(.system(.headline, design: .rounded, weight: .bold)).foregroundStyle(.primary).textCase(nil)
            .accessibilityAddTraits(.isHeader)
    }

    func cardTitle() -> some View { font(.system(.title2, design: .rounded, weight: .bold)) }
}

/// A list section with the app's section heading.
struct TitledSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) { (self.title, self.content) = (title, content()) }

    var body: some View { Section { content } header: { Text(title).sectionTitle() } }
}

/// For a row that opens a sheet, so it looks tappable like its neighbours.
struct RowChevron: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
    }
}

/// A list row's title: the icon in the app's accent and the words in plain ink, however the row works.
struct RowLabel: View {
    let title: String
    let systemImage: String
    init(_ title: String, systemImage: String) { (self.title, self.systemImage) = (title, systemImage) }

    var body: some View {
        Label { Text(title).foregroundStyle(Color.primary) } icon: { Image(systemName: systemImage).foregroundStyle(Theme.accent) }
    }
}

// MARK: - Buttons

private struct PressFeedback: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isPressed: Bool

    func body(content: Content) -> some View {
        content
            .opacity(isPressed ? 0.85 : 1)
            .scaleEffect(isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isPressed)
    }
}

/// The one main action on a screen. There is only one of these at a time.
struct PrimaryActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.title3, design: .rounded, weight: .heavy))
            .multilineTextAlignment(.center)
            .foregroundStyle(isEnabled ? Color.white : Color.secondary)
            .listItemTint(isEnabled ? .white : .secondary) // Lists would otherwise tint label icons.
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(isEnabled ? AnyShapeStyle(Theme.action) : AnyShapeStyle(.quaternary), in: .control)
            .contentShape(.control)
            .modifier(PressFeedback(isPressed: configuration.isPressed))
    }
}

/// Everything else that fills the width: the same shape and height as the main action, in a softer colour.
struct SecondaryActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let ink = !isEnabled ? Color.secondary : configuration.role == .destructive ? Theme.danger : Theme.accent
        configuration.label
            .font(.system(.headline, design: .rounded, weight: .bold))
            .multilineTextAlignment(.center)
            .foregroundStyle(ink)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(isEnabled ? AnyShapeStyle(Theme.accentSoft) : AnyShapeStyle(.quaternary), in: .control)
            .contentShape(.control)
            .modifier(PressFeedback(isPressed: configuration.isPressed))
    }
}

/// A button beside other content: "Change", "Accept", a ticket's price.
struct SmallActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        let ink = !isEnabled ? Color.secondary : prominent ? .white : configuration.role == .destructive ? Theme.danger : Theme.accent
        configuration.label
            .font(.system(.subheadline, design: .rounded, weight: .bold))
            .foregroundStyle(ink)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .frame(minHeight: 36)
            .background(!isEnabled ? AnyShapeStyle(.quaternary) : AnyShapeStyle(prominent ? Theme.action : Theme.accentSoft), in: Capsule())
            .frame(minHeight: 44) // Easier to hit than it looks.
            .contentShape(Rectangle())
            .modifier(PressFeedback(isPressed: configuration.isPressed))
    }
}

/// A round button on a map.
struct MapControlStyle: ButtonStyle {
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(isOn ? Color.white : Color.primary)
            .frame(width: 44, height: 44)
            .background(isOn ? Theme.action : Theme.card, in: Circle())
            .shadow(color: .black.opacity(0.14), radius: 6, y: 2)
            .contentShape(Circle())
            .modifier(PressFeedback(isPressed: configuration.isPressed))
    }
}

extension ButtonStyle where Self == PrimaryActionStyle {
    static var primaryAction: PrimaryActionStyle { PrimaryActionStyle() }
}

extension ButtonStyle where Self == SecondaryActionStyle {
    static var secondaryAction: SecondaryActionStyle { SecondaryActionStyle() }
}

extension ButtonStyle where Self == SmallActionStyle {
    static var smallAction: SmallActionStyle { SmallActionStyle() }
    static func smallAction(prominent: Bool) -> SmallActionStyle { SmallActionStyle(prominent: prominent) }
}

extension ButtonStyle where Self == MapControlStyle {
    static var mapControl: MapControlStyle { MapControlStyle() }
    static func mapControl(isOn: Bool) -> MapControlStyle { MapControlStyle(isOn: isOn) }
}

extension View {
    /// Lets a full-width button fill a form or list row edge to edge.
    func primaryActionRow() -> some View {
        listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
    }
}

// MARK: - Choices

/// One option in a row of choices, such as session lengths.
struct ChoiceChip: View {
    let title: String
    var subtitle: String? = nil
    let selected: Bool

    var body: some View {
        VStack(spacing: 2) {
            Text(title).font(.system(.headline, design: .rounded, weight: .bold))
            if let subtitle { Text(subtitle).font(.caption).opacity(0.85) }
        }
        .lineLimit(1)
        .frame(minWidth: 52, minHeight: 36)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .foregroundStyle(selected ? .white : .primary)
        .background(selected ? Theme.action : Theme.card, in: .inset)
        .contentShape(.inset)
    }
}

// MARK: - Links

/// Closes whatever sheet is open, so a link that arrives can show its own screen instead of waiting behind it.
@MainActor
enum OpenSheets {
    static func close(in window: UIWindow? = nil) async {
        let window = window ?? UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        guard let root = window?.rootViewController, root.presentedViewController != nil else { return }
        await withCheckedContinuation { done in root.dismiss(animated: true) { done.resume() } }
        // SwiftUI marks the sheet closed just after UIKit finishes.
        try? await Task.sleep(for: .milliseconds(100))
    }
}
