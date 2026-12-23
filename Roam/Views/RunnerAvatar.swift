import SwiftUI

/// The markers a person can run as. Every one keeps the orange disc and white ring,
/// so "you" never looks like a friend, whose markers are blue.
enum RunnerIcon: String, CaseIterable, Identifiable {
    case runner, walker, cyclist, hare, tortoise, paw, scholar, book

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .runner: "figure.run"
        case .walker: "figure.walk"
        case .cyclist: "bicycle"
        case .hare: "hare.fill"
        case .tortoise: "tortoise.fill"
        case .paw: "pawprint.fill"
        case .scholar: "graduationcap.fill"
        case .book: "book.fill"
        }
    }

    var label: String {
        switch self {
        case .runner: "Runner"
        case .walker: "Walker"
        case .cyclist: "Cyclist"
        case .hare: "Hare"
        case .tortoise: "Tortoise"
        case .paw: "Paw print"
        case .scholar: "Graduation cap"
        case .book: "Book"
        }
    }
}

extension Profile {
    /// Falls back to the runner when nothing is chosen, or a newer version's icon isn't known here.
    var icon: RunnerIcon { runnerIcon.flatMap(RunnerIcon.init) ?? .runner }
}

/// "You", wherever Roam draws you. Without a store in the environment it shows the default runner.
struct RunnerDot: View {
    @Environment(AppStore.self) private var store: AppStore?
    var size: CGFloat = 34

    var body: some View {
        RunnerBadge(icon: store?.state.profile?.icon ?? .runner, size: size)
            .accessibilityLabel("You")
    }
}

struct RunnerBadge: View {
    var icon: RunnerIcon
    var size: CGFloat

    var body: some View {
        Image(systemName: icon.symbol)
            .resizable().scaledToFit()
            .fontWeight(.bold)
            .frame(width: size * 0.54, height: size * 0.54)
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Theme.orange, in: Circle())
            .overlay(Circle().stroke(.white, lineWidth: 3))
            .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
    }
}

struct RunnerAvatarPicker: View {
    @Environment(AppStore.self) private var store
    @ScaledMetric private var tile: CGFloat = 76

    private var selected: RunnerIcon { store.state.profile?.icon ?? .runner }

    var body: some View {
        Form {
            Section {
                RunnerDot(size: 88)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
            }
            .listRowBackground(Color.clear)

            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: tile), spacing: 12)], spacing: 16) {
                    ForEach(RunnerIcon.allCases) { icon in
                        Button { store.updateProfile { $0.runnerIcon = icon.rawValue } } label: { choice(icon) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(icon.label)
                            .accessibilityAddTraits(icon == selected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 8)
            } header: {
                Text("Icon")
            } footer: {
                Text("Your marker on maps and during runs. Friends are always shown in blue.")
            }
        }
        .navigationTitle("Your runner")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choice(_ icon: RunnerIcon) -> some View {
        VStack(spacing: 8) {
            RunnerBadge(icon: icon, size: 48)
                .padding(5)
                .overlay { if icon == selected { Circle().stroke(Theme.orange, lineWidth: 3) } }
                .overlay(alignment: .bottomTrailing) {
                    if icon == selected {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette).foregroundStyle(.white, Theme.action)
                    }
                }
            Text(icon.label).font(.caption).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .contentShape(Rectangle())
    }
}
