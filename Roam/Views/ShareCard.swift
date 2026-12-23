import SwiftUI
import MapKit
import UniformTypeIdentifiers

enum ShareStyle: String, CaseIterable, Identifiable {
    case route = "Route"
    case map = "Map"
    case sticker = "Sticker"
    var id: String { rawValue }
}

/// A 9:16 study recap, rendered at 1080×1920 for Instagram stories. Study time leads; the virtual
/// journey supports it. Private goals and reflections must never be drawn here.
struct ShareCardView: View {
    let record: RunRecord
    let style: ShareStyle
    var mapImage: UIImage?

    static let size = CGSize(width: 360, height: 640)

    private var isSticker: Bool { style == .sticker }

    var body: some View {
        ZStack {
            background
            VStack(alignment: .leading, spacing: 0) {
                if !isSticker { topBar }
                Spacer(minLength: 0)
                if style != .map {
                    RouteLine(points: record.path)
                        .shadow(color: .black.opacity(isSticker ? 0.5 : 0.3), radius: 4)
                        .frame(height: 210)
                        .padding(.horizontal, 12)
                    Spacer(minLength: 0)
                }
                stats
            }
            .padding(28)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var background: some View {
        switch style {
        case .sticker:
            Color.clear
        case .map:
            if let mapImage {
                Image(uiImage: mapImage).resizable().scaledToFill()
                    .frame(width: Self.size.width, height: Self.size.height).clipped()
                    .overlay(softenedMap(mapImage))
                    .overlay(LinearGradient(colors: [.black.opacity(0.55), .clear, .clear, .black.opacity(0.7)],
                                            startPoint: .top, endPoint: .bottom))
            } else {
                LinearGradient(colors: [Theme.dusk, Theme.night], startPoint: .top, endPoint: .bottom)
            }
        case .route:
            ZStack {
                LinearGradient(colors: [Theme.dusk, Theme.night], startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [Theme.orange.opacity(0.35), .clear], center: .init(x: 0.5, y: 0.35),
                               startRadius: 10, endRadius: 260)
            }
        }
    }

    /// Softens map labels behind the top bar and stats so they don't collide with the text. The strip along
    /// the bottom edge stays sharp because Apple's map attribution is there and must stay readable.
    private func softenedMap(_ image: UIImage) -> some View {
        Image(uiImage: image).resizable().scaledToFill()
            .frame(width: Self.size.width, height: Self.size.height)
            .blur(radius: 6, opaque: true)
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.black, .black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 76)
                    Color.clear
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 36)
                    Color.black.frame(height: Self.softenedHeight - 36)
                    Color.clear.frame(height: Self.attributionHeight)
                }
            }
    }

    static let softenedHeight: CGFloat = 230
    static let attributionHeight: CGFloat = 30

    private var topBar: some View {
        HStack {
            Wordmark()
            Spacer()
            Text(record.startDate.formatted(.dateTime.month(.abbreviated).day().year()))
                .font(.system(size: 13, weight: .semibold))
                .opacity(0.8)
        }
    }

    private var stats: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(record.isGroup ? "VIRTUAL GROUP STUDY RUN" : "VIRTUAL STUDY RUN")
                .font(.system(size: 12, weight: .heavy, design: .rounded)).tracking(1.5)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Theme.action, in: Capsule())
            Text(Fmt.duration(record.duration))
                .font(.system(size: 68, weight: .black, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.5)
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("logged study time").font(.system(size: 17, weight: .bold, design: .rounded))
                    Text("\(Fmt.km(record.distanceKm)) virtual km")
                        .font(.system(size: 20, weight: .heavy, design: .rounded)).padding(.top, 12)
                    Text(record.routeLabel)
                        .font(.system(size: 15, weight: .semibold, design: .rounded)).opacity(0.85)
                        .lineLimit(2).minimumScaleFactor(0.7)
                }
                Spacer(minLength: 0)
                CityStamp(record: record)
            }
            if isSticker { Wordmark(size: 15).padding(.top, 14) }
        }
        .shadow(color: .black.opacity(isSticker ? 0.6 : 0), radius: 3)
    }
}

/// A passport-style stamp for where the virtual journey stands. It says "near" or "toward", because
/// finishing a session doesn't always collect a city.
struct CityStamp: View {
    let record: RunRecord

    static func text(for record: RunRecord) -> (caption: String, place: String) {
        if let place = record.endPlace { return ("VIRTUALLY NEAR", place) }
        return record.explore ? ("EXPLORING", record.legFrom) : ("ON THE WAY TO", record.legTo)
    }

    /// The collectable city on the stamp. Another town with the same name doesn't count.
    static func city(for record: RunRecord) -> City? {
        let name = text(for: record).place
        return Cities.all.first { city in
            guard city.name == name else { return false }
            guard record.endPlace != nil, let end = record.path.last else { return true }
            return Geo.distanceKm(end, city.coordinate) < 60
        }
    }

    var body: some View {
        let text = Self.text(for: record)
        VStack(spacing: 2) {
            Text(text.caption).font(.system(size: 7, weight: .bold, design: .rounded)).tracking(0.5)
            if let city = Self.city(for: record) {
                Text(city.emoji).font(.system(size: 20))
            } else {
                RouteMark().frame(width: 20, height: 20)
            }
            Text(text.place.uppercased()).font(.system(size: 12, weight: .black, design: .rounded))
                .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.6)
        }
        .padding(12)
        .frame(width: 106, height: 106)
        .overlay(Circle().inset(by: 5).stroke(.white.opacity(0.7), lineWidth: 1))
        .overlay(Circle().stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [1, 5])))
        .rotationEffect(.degrees(-9))
    }
}

struct Wordmark: View {
    var size: CGFloat = 20
    var body: some View {
        HStack(spacing: 6) {
            RouteMark().frame(width: size * 1.2, height: size * 1.2)
            Text("ROAM").font(.system(size: size, weight: .black, design: .rounded)).tracking(1.5)
        }
    }
}

/// The winding route from the app icon.
struct RouteMark: View {
    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let start = CGPoint(x: side * 0.1, y: side * 0.88), end = CGPoint(x: side * 0.88, y: side * 0.14)
            Path { path in
                path.move(to: start)
                path.addCurve(to: CGPoint(x: side * 0.5, y: side * 0.52),
                              control1: CGPoint(x: side * 0.5, y: side * 0.92), control2: CGPoint(x: side * 0.16, y: side * 0.54))
                path.addCurve(to: end, control1: CGPoint(x: side * 0.86, y: side * 0.5), control2: CGPoint(x: side * 0.5, y: side * 0.14))
            }
            .stroke(Theme.orange, style: StrokeStyle(lineWidth: side * 0.15, lineCap: .round))
            Circle().fill(.white).frame(width: side * 0.2).position(start)
            Circle().fill(Theme.orange).frame(width: side * 0.28).position(end)
        }
    }
}

/// The session's route drawn like the logo: a white start and an orange finish.
private struct RouteLine: View {
    let points: [Coordinate]

    var body: some View {
        GeometryReader { proxy in
            let shape = RouteShape(points: points)
            let line = shape.fitted(in: CGRect(origin: .zero, size: proxy.size))
            shape.stroke(Theme.orange, style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
            if let start = line.first, let end = line.last {
                Circle().fill(.white).frame(width: 15).position(start)
                Circle().fill(Theme.orange).stroke(.white, lineWidth: 3).frame(width: 20).position(end)
            }
        }
    }
}

/// Draws a lat/lon polyline fitted (aspect-preserving) into its frame – the "trail shape".
struct RouteShape: Shape {
    let points: [Coordinate]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addLines(fitted(in: rect))
        return path
    }

    func fitted(in rect: CGRect) -> [CGPoint] {
        guard points.count >= 2 else { return [] }
        let mp = points.map(\.mapPoint)
        let minX = mp.map(\.x).min()!, maxX = mp.map(\.x).max()!
        let minY = mp.map(\.y).min()!, maxY = mp.map(\.y).max()!
        let w = max(maxX - minX, 1e-9), h = max(maxY - minY, 1e-9)
        let scale = min(rect.width / w, rect.height / h)
        let ox = rect.midX - (minX + w / 2 - minX) * scale
        let oy = rect.midY - (minY + h / 2 - minY) * scale
        return mp.map { CGPoint(x: ox + ($0.x - minX) * scale, y: oy + ($0.y - minY) * scale) }
    }
}

/// PNG export (keeps transparency for the sticker style).
struct ShareableImage: Transferable {
    let image: UIImage

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.image.pngData() ?? Data() }
            .suggestedFileName("roam-run.png")
    }
}

@MainActor
enum ShareCardRenderer {
    static func render(_ record: RunRecord, style: ShareStyle, mapImage: UIImage?) -> UIImage? {
        let renderer = ImageRenderer(content: ShareCardView(record: record, style: style, mapImage: mapImage))
        renderer.scale = 3 // 1080 × 1920
        renderer.isOpaque = style != .sticker
        return renderer.uiImage
    }
}
