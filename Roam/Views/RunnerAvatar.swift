import ImageIO
import PhotosUI
import SwiftUI

/// The markers a person can run as. Every one keeps the orange disc and white ring,
/// so "you" never looks like a friend, whose markers are teal.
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

/// Profile photos are kept tiny because they live in the saved journey file.
@MainActor
enum AvatarPhoto {
    static let side = 256
    private static var latest: (data: Data, image: UIImage)?

    /// Shrinks a picked photo to a small square. Re-encoding also drops its location and camera details.
    nonisolated static func prepare(_ original: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(original as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double,
              let height = properties[kCGImagePropertyPixelHeight] as? Double, min(width, height) > 0 else { return nil }
        // Scale the short side to `side`; cap very long panoramas so they can't use much memory.
        let longest = min(Double(side) * max(width, height) / min(width, height), 4_096)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longest,
        ]
        guard let scaled = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: scaled)
        let target = CGSize(width: side, height: side)
        let fill = max(target.width / image.size.width, target.height / image.size.height)
        let drawn = CGSize(width: image.size.width * fill, height: image.size.height * fill)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).jpegData(withCompressionQuality: 0.75) { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: target))
            image.draw(in: CGRect(x: (target.width - drawn.width) / 2, y: (target.height - drawn.height) / 2,
                                  width: drawn.width, height: drawn.height))
        }
    }

    /// The running avatar redraws every frame, so the last photo stays decoded.
    static func image(_ data: Data) -> UIImage? {
        if let latest, latest.data == data { return latest.image }
        guard let image = UIImage(data: data) else { return nil }
        latest = (data, image)
        return image
    }
}

/// "You", wherever Roam draws you. Without a store in the environment it shows the default runner.
struct RunnerDot: View {
    @Environment(AppStore.self) private var store: AppStore?
    var size: CGFloat = 34

    var body: some View {
        let profile = store?.state.profile
        RunnerBadge(icon: profile?.icon ?? .runner, photo: profile?.photo.flatMap(AvatarPhoto.image), size: size)
            .accessibilityLabel("You")
    }
}

struct RunnerBadge: View {
    var icon: RunnerIcon
    var photo: UIImage?
    var size: CGFloat

    var body: some View {
        content
            .frame(width: size, height: size)
            .background(Theme.action, in: Circle())
            // A photo keeps an orange ring inside the white one, so it still reads as you.
            .overlay { if photo != nil { Circle().inset(by: 3).stroke(Theme.orange, lineWidth: 3) } }
            .overlay(Circle().stroke(.white, lineWidth: 3))
            .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
    }

    @ViewBuilder private var content: some View {
        if let photo {
            Image(uiImage: photo).resizable().scaledToFill().frame(width: size, height: size).clipShape(Circle())
        } else {
            Image(systemName: icon.symbol)
                .resizable().scaledToFit()
                .fontWeight(.bold)
                .frame(width: size * 0.54, height: size * 0.54)
                .foregroundStyle(.white)
        }
    }
}

struct RunnerAvatarPicker: View {
    @Environment(AppStore.self) private var store
    @ScaledMetric private var tile: CGFloat = 76
    @State private var picked: PhotosPickerItem?
    @State private var isLoading = false
    @State private var failed = false

    private var hasPhoto: Bool { store.state.profile?.photo != nil }
    private var selected: RunnerIcon? { hasPhoto ? nil : store.state.profile?.icon ?? .runner }

    var body: some View {
        Form {
            Section {
                RunnerDot(size: 88)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
            }
            .listRowBackground(Color.clear)

            Section {
                PhotosPicker(selection: $picked, matching: .images) {
                    HStack {
                        Label(hasPhoto ? "Change photo" : "Use a photo", systemImage: "photo")
                        if isLoading { Spacer(); ProgressView() }
                    }
                }
                .disabled(isLoading)
                if hasPhoto {
                    Button("Remove photo", role: .destructive) { store.updateProfile { $0.photo = nil } }
                }
            } header: {
                Text("Photo").sectionTitle()
            } footer: {
                Text("Only you see your photo. Roam doesn’t upload it.")
            }

            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: tile), spacing: 12)], spacing: 16) {
                    ForEach(RunnerIcon.allCases) { icon in
                        Button {
                            picked = nil // A photo still loading must not undo this choice.
                            store.updateProfile { $0.runnerIcon = icon.rawValue; $0.photo = nil }
                        } label: { choice(icon) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(icon.label)
                            .accessibilityAddTraits(icon == selected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 8)
            } header: {
                Text("Runner").sectionTitle()
            } footer: {
                Text(hasPhoto ? "Choosing a runner replaces your photo." : "Your marker on maps and during sessions. Friends are always shown in teal.")
            }
        }
        .task(id: picked) { await usePicked() }
        .alert("Couldn’t use that photo", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: { Text("Try another photo.") }
        .roamPage()
        .navigationTitle("Photo and runner")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func usePicked() async {
        guard let item = picked else { isLoading = false; return }
        let account = store.accountID
        isLoading = true
        let original = try? await item.loadTransferable(type: Data.self)
        let photo = await Task.detached(priority: .userInitiated) { original.flatMap(AvatarPhoto.prepare) }.value
        // Never put one person's photo on another account, or a cancelled pick over a newer one.
        guard !Task.isCancelled, store.accountID == account else { return }
        isLoading = false
        picked = nil
        if let photo { store.updateProfile { $0.photo = photo } } else { failed = true }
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
