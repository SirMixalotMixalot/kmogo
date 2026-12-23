import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

struct RecapRenderRequest: Equatable {
    let record: RunRecord
    let style: ShareStyle

    static func == (lhs: Self, rhs: Self) -> Bool {
        // Attendance is private session detail, not a PNG element. A history
        // refresh must not blank/re-render the export while someone is sharing.
        var left = lhs.record, right = rhs.record
        left.crewAttendance = nil
        right.crewAttendance = nil
        return lhs.style == rhs.style && left == right
    }
}

struct RenderedRecap {
    let image: UIImage
    let data: Data
    let filename: String
}

@MainActor @Observable
final class RecapExportStore {
    private(set) var result: RenderedRecap?
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    @ObservationIgnored private var generation = 0
    /// The session's map, shown behind the summary and on the Map card.
    /// Nil while loading, when offline, or without a saved route.
    private(set) var routeMap: UIImage?
    @ObservationIgnored private var mapPath: [Coordinate]?
    @ObservationIgnored private var mapTask: Task<UIImage?, Never>?
    @ObservationIgnored private let map: @MainActor ([Coordinate]) async -> UIImage?
    @ObservationIgnored private let render: @MainActor (RunRecord, ShareStyle, UIImage?) -> UIImage?

    init(map: @escaping @MainActor ([Coordinate]) async -> UIImage? = {
        await MapSnapshot.make(path: $0, size: ShareCardView.size, accent: Theme.uiOrange)
    }, render: @escaping @MainActor (RunRecord, ShareStyle, UIImage?) -> UIImage? = {
        ShareCardRenderer.render($0, style: $1, mapImage: $2)
    }) {
        self.map = map
        self.render = render
    }

    /// Returns the saved snapshot, or joins the one in progress, so the summary and the card share a single request.
    @discardableResult
    func loadMap(_ path: [Coordinate]) async -> UIImage? {
        guard path.count >= 2 else { return nil }
        if mapPath != path { clearMap() }
        if let routeMap { return routeMap }
        let task = mapTask ?? Task {
            let image = await map(path)
            guard !Task.isCancelled else { return nil }
            routeMap = image
            mapTask = nil
            return image
        }
        mapPath = path
        mapTask = task
        return await task.value
    }

    private func clearMap() {
        mapTask?.cancel()
        mapTask = nil
        mapPath = nil
        routeMap = nil
    }

    func load(_ request: RecapRenderRequest) async {
        generation += 1
        let requested = generation
        result = nil // Never export the previous style or a different session while loading.
        errorMessage = nil
        isLoading = true
        defer { if requested == generation { isLoading = false } }
        var mapImage: UIImage?
        if request.style == .map {
            guard request.record.path.count >= 2 else {
                errorMessage = "This session has no saved route. Choose Route or Sticker to export its stats."
                return
            }
            mapImage = await loadMap(request.record.path)
            guard requested == generation, !Task.isCancelled else { return }
            guard mapImage != nil else {
                errorMessage = "The map couldn’t load. Try again, or choose Route or Sticker to export offline."
                return
            }
        }
        guard requested == generation, !Task.isCancelled else { return }
        guard let image = render(request.record, request.style, mapImage), let data = image.pngData() else {
            errorMessage = "Couldn’t generate this PNG. Please try again."
            return
        }
        result = RenderedRecap(image: image, data: data, filename: Self.filename(request))
    }

    func cancel() {
        generation += 1
        isLoading = false
        result = nil
        clearMap()
    }

    static func filename(_ request: RecapRenderRequest) -> String {
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "yyyy-MM-dd-HHmm"
        return "roam-\(date.string(from: request.record.startDate))-\(request.style.rawValue.lowercased())-\(request.record.id.uuidString.prefix(8).lowercased()).png"
    }
}

struct ShareablePNG: Transferable {
    let data: Data
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.data }
            .suggestedFileName("roam-study-session.png")
    }
}

struct RecapPNGDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.png] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
