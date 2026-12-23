import SwiftUI
import XCTest
@testable import Roam

@MainActor
final class SummaryBackgroundTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func record() -> RunRecord {
        RunRecord(startDate: start, endDate: start + 1800, plannedKm: 5, distanceKm: 5, paceSecPerKm: 360,
            path: [Coordinate(lat: 43.46, lon: -80.52), Coordinate(lat: 43.52, lon: -80.4)],
            legFrom: "Waterloo", legTo: "Toronto", completed: true, distractions: 0, coins: 50,
            studyGoal: "Finish the lab write-up")
    }

    /// A white map is the hardest background for white text. The green edge stands in for Apple's attribution.
    private func sampleMap() -> UIImage {
        let size = ShareCardView.size
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor.white.setFill(); context.fill(CGRect(origin: .zero, size: size))
            UIColor.green.setFill()
            context.fill(CGRect(x: 0, y: size.height - 20, width: size.width, height: 20))
        }
    }

    func testSummaryAndMapCardShareOneSnapshot() async {
        var calls = 0
        let exporter = RecapExportStore(map: { _ in calls += 1; await Task.yield(); return self.sampleMap() })
        let run = record()
        async let background = exporter.loadMap(run.path)
        async let card: Void = exporter.load(RecapRenderRequest(record: run, style: .map))
        let map = await background
        await card
        XCTAssertNotNil(map)
        XCTAssertNotNil(exporter.result)
        XCTAssertTrue(exporter.routeMap === map)
        XCTAssertEqual(calls, 1)
    }

    func testFailedMapLeavesThePlainSummaryAndCanBeRetried() async {
        var online = false
        let exporter = RecapExportStore(map: { _ in online ? self.sampleMap() : nil })
        let run = record()
        await exporter.loadMap(run.path)
        await exporter.load(RecapRenderRequest(record: run, style: .route))
        XCTAssertNil(exporter.routeMap)
        XCTAssertNil(exporter.errorMessage, "A missing background must not look like an export failure")
        XCTAssertNotNil(exporter.result)
        online = true
        await exporter.load(RecapRenderRequest(record: run, style: .map))
        XCTAssertNotNil(exporter.routeMap)
    }

    func testLeavingTheSummaryCancelsThePendingMap() async {
        let started = expectation(description: "Map request started")
        var continuation: CheckedContinuation<Void, Never>?
        var sawCancellation = false
        let exporter = RecapExportStore(map: { _ in
            await withCheckedContinuation { continuation = $0; started.fulfill() }
            sawCancellation = Task.isCancelled
            return self.sampleMap()
        })
        let run = record()
        let pending = Task { await exporter.loadMap(run.path) }
        await fulfillment(of: [started], timeout: 2)
        exporter.cancel()
        continuation?.resume()
        let late = await pending.value
        XCTAssertNil(late)
        XCTAssertTrue(sawCancellation)
        XCTAssertNil(exporter.routeMap)
    }

    func testSummaryShowsTheMapAndItsAttributionInEveryAppearance() throws {
        for (name, scheme, type) in [("light", ColorScheme.light, DynamicTypeSize.large), ("dark", .dark, .large),
                                     ("light-large-text", .light, .accessibility3)] {
            let image = try screenshot(named: "summary-map-\(name)", map: sampleMap(), scheme: scheme, type: type)
            XCTAssertGreaterThan(try count(in: image) { $0 < 60 && $1 > 160 && $2 < 60 }, 2_000, "Attribution hidden in \(name)")
            // Behind the header, even a white map must be dark enough for white text (4.5:1 needs 118 or less).
            let margin = try XCTUnwrap(image.cropping(to: CGRect(x: 2, y: 200, width: 8, height: 40)))
            XCTAssertEqual(try count(in: margin) { r, _, _ in (40...118).contains(r) }, 8 * 40, "Map missing or too bright in \(name)")
        }
    }

    /// The map images are larger than what shows of them, and a clipped image still catches touches.
    func testTheMapNeverBlocksTouches() async throws {
        let exporter = RecapExportStore(map: { _ in self.sampleMap() })
        let run = record()
        await exporter.loadMap(run.path)
        let store = AppStore(fileURL: nil, notificationsEnabled: false)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView:
            RunSummaryView(record: run, isNew: false, exporter: exporter) {}
                .environment(store).environment(GroupRunStore()))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(400))
        for height in [0.3, 0.5, 0.7, 0.85] {
            var view = window.hitTest(CGPoint(x: window.bounds.midX, y: window.bounds.height * height), with: nil)
            while let current = view, !(current is UIScrollView) { view = current.superview }
            XCTAssertNotNil(view, "The summary can't be scrolled from \(height) of the way down")
        }
    }

    func testSummaryWithoutAMapKeepsThePlainBackground() throws {
        let image = try screenshot(named: "summary-no-map", map: nil, scheme: .light, type: .large)
        let margin = try XCTUnwrap(image.cropping(to: CGRect(x: 2, y: 200, width: 8, height: 40)))
        XCTAssertEqual(try count(in: margin) { r, g, b in abs(r - 250) < 3 && abs(g - 245) < 3 && abs(b - 239) < 3 }, 8 * 40, "Not the app's page colour")
    }

    private func screenshot(named name: String, map: UIImage?, scheme: ColorScheme, type: DynamicTypeSize) throws -> CGImage {
        let store = AppStore(fileURL: nil, notificationsEnabled: false)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        window.rootViewController = UIHostingController(rootView:
            RunSummaryView(record: record(), isNew: false, onDone: {}, exporter: RecapExportStore(map: { _ in map }))
                .environment(store).environment(GroupRunStore()).tint(Theme.accent).dynamicTypeSize(type))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        RunLoop.main.run(until: Date() + 1.5)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        return try XCTUnwrap(image.cgImage)
    }

    private func count(in image: CGImage, where matches: (Int, Int, Int) -> Bool) throws -> Int {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try XCTUnwrap(CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return stride(from: 0, to: pixels.count, by: 4).filter {
            matches(Int(pixels[$0]), Int(pixels[$0 + 1]), Int(pixels[$0 + 2]))
        }.count
    }
}
