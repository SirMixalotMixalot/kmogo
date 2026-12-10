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
    @ObservationIgnored private var cachedMap: UIImage?
    @ObservationIgnored private var cachedPath: [Coordinate]?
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
            mapImage = cachedPath == request.record.path ? cachedMap : nil
            if mapImage == nil { mapImage = await map(request.record.path) }
            guard requested == generation, !Task.isCancelled else { return }
            guard let mapImage else {
                errorMessage = "The map couldn’t load. Try again, or choose Route or Sticker to export offline."
                return
            }
            cachedMap = mapImage
            cachedPath = request.record.path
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
        cachedMap = nil
        cachedPath = nil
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
