import SwiftUI
import XCTest
@testable import Roam

@MainActor
final class ShareCardBlurTests: XCTestCase {
    /// One-point stripes disappear when blurred, so contrast shows which parts of the map stay sharp.
    func testMapIsSoftenedBehindTheStatsButNotOverTheRouteOrAttribution() throws {
        let size = ShareCardView.size
        let stripes = UIGraphicsImageRenderer(size: size).image { context in
            UIColor.black.setFill(); context.fill(CGRect(origin: .zero, size: size))
            UIColor.white.setFill()
            for x in stride(from: 0, to: size.width, by: 4) { context.fill(CGRect(x: x, y: 0, width: 2, height: size.height)) }
        }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let record = RunRecord(startDate: start, endDate: start + 1800, plannedKm: 5, distanceKm: 5, paceSecPerKm: 360,
            path: [Coordinate(lat: 43.46, lon: -80.52), Coordinate(lat: 43.52, lon: -80.4)],
            legFrom: "Waterloo", legTo: "Toronto", completed: true, distractions: 0, coins: 50)
        let image = try XCTUnwrap(ShareCardRenderer.render(record, style: .map, mapImage: stripes)?.cgImage)
        XCTAssertEqual(image.width, 1080)

        // Sample the right-hand margin, where the card draws no text.
        func contrast(atY y: CGFloat) throws -> Int {
            let row = try XCTUnwrap(image.cropping(to: CGRect(x: 1010, y: y * 3, width: 60, height: 1)))
            var pixels = [UInt8](repeating: 0, count: 60 * 4)
            let context = try XCTUnwrap(CGContext(data: &pixels, width: 60, height: 1, bitsPerComponent: 8, bytesPerRow: 240,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(row, in: CGRect(x: 0, y: 0, width: 60, height: 1))
            let red = stride(from: 0, to: 240, by: 4).map { Int(pixels[$0]) }
            // Compare pixels half a stripe apart, so a smooth brightness change doesn't count.
            return (0..<54).map { abs(red[$0] - red[$0 + 6]) }.max()!
        }
        XCTAssertGreaterThan(try contrast(atY: 300), 150)
        XCTAssertLessThan(try contrast(atY: 520), 12)
        XCTAssertGreaterThan(try contrast(atY: size.height - 12), 20, "Apple's map attribution must stay readable")
    }
}
