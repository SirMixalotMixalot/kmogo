import SwiftUI
import Vision
import XCTest
@testable import Roam

@MainActor
final class StudyFirstCardTests: XCTestCase {
    private func record(endPlace: String? = "Guelph", explore: Bool = false, goal: String? = nil) -> RunRecord {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var run = RunRecord(startDate: start, endDate: start + 3900, plannedKm: 12, distanceKm: 10.83, paceSecPerKm: 360,
            path: [Coordinate(lat: 43.46, lon: -80.52), Coordinate(lat: 43.5, lon: -80.3), Coordinate(lat: 43.54, lon: -80.25)],
            legFrom: "Waterloo", legTo: "Toronto", endPlace: endPlace, completed: true, distractions: 0, coins: 50, explore: explore)
        run.id = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        run.studyGoal = goal
        run.goalOutcome = goal == nil ? nil : .partly
        return run
    }

    private func darkMap() -> UIImage {
        UIGraphicsImageRenderer(size: ShareCardView.size).image { context in
            UIColor.darkGray.setFill(); context.fill(CGRect(origin: .zero, size: ShareCardView.size))
        }
    }

    /// Reads the card the way a viewer would, so the check covers what is drawn rather than how it is built.
    private func lines(on style: ShareStyle, _ record: RunRecord) throws -> [(text: String, height: CGFloat)] {
        let card = try XCTUnwrap(ShareCardRenderer.render(record, style: style, mapImage: darkMap()))
        // Text recognition needs a backdrop behind the transparent sticker.
        let image = UIGraphicsImageRenderer(size: card.size).image { context in
            UIColor.black.setFill(); context.fill(CGRect(origin: .zero, size: card.size))
            card.draw(at: .zero)
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: XCTUnwrap(image.cgImage)).perform([request])
        return (request.results ?? []).compactMap { result in
            result.topCandidates(1).first.map { ($0.string.lowercased(), result.boundingBox.height) }
        }
    }

    func testEveryStyleLeadsWithStudyTimeAndSaysItIsVirtual() throws {
        for style in ShareStyle.allCases {
            let lines = try lines(on: style, record())
            let text = lines.map(\.text).joined(separator: " | ")
            let hero = try XCTUnwrap(lines.max { $0.height < $1.height })
            XCTAssertTrue(hero.text.contains("5m"), "\(style): biggest text was \(hero.text)")
            for expected in ["virtual study run", "logged study time", "10.83 virtual km", "waterloo", "guelph"] {
                XCTAssertTrue(text.contains(expected), "\(style) is missing \(expected): \(text)")
            }
            XCTAssertFalse(text.contains("pace"), "\(style) should not read like a fitness result")
        }
    }

    func testPrivateGoalsAndReflectionsNeverChangeTheCard() throws {
        for style in ShareStyle.allCases {
            let plain = try pixels(style, record())
            XCTAssertLessThanOrEqual(largestDifference(plain, try pixels(style, record(goal: "Private assignment"))), 8, "\(style)")
            // The same comparison must notice a real change of text.
            XCTAssertGreaterThan(largestDifference(plain, try pixels(style, record(endPlace: "Private assignment"))), 60, "\(style)")
        }
    }

    /// Renders to plain bytes. Shadows and blurs can vary by a hair between identical renders, so files can't be compared.
    private func pixels(_ style: ShareStyle, _ record: RunRecord) throws -> [UInt8] {
        let image = try XCTUnwrap(ShareCardRenderer.render(record, style: style, mapImage: darkMap())?.cgImage)
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try XCTUnwrap(CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes
    }

    private func largestDifference(_ a: [UInt8], _ b: [UInt8]) -> Int {
        guard a.count == b.count else { return 255 }
        return a.withUnsafeBufferPointer { a in
            b.withUnsafeBufferPointer { b in
                var largest = 0
                for i in 0..<a.count { largest = max(largest, abs(Int(a[i]) - Int(b[i]))) }
                return largest
            }
        }
    }

    func testStampNeverClaimsACityThatWasNotReached() {
        XCTAssertTrue(CityStamp.text(for: record()) == ("VIRTUALLY NEAR", "Guelph"))
        XCTAssertTrue(CityStamp.text(for: record(endPlace: nil)) == ("ON THE WAY TO", "Toronto"))
        XCTAssertTrue(CityStamp.text(for: record(endPlace: nil, explore: true)) == ("EXPLORING", "Waterloo"))
    }

    func testArrivingOfflineIsStampedAsArrived() async {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let store = AppStore(fileURL: nil, routeProvider: { a, b in RouteResult(path: [a, b], km: 10, mode: .foot) },
                             placeNamer: { _ in nil }, notificationsEnabled: false)
        store.clock = { now }
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        await store.setDestination(Cities.city(id: "toronto")!)
        for km in [4.0, 6] {
            store.startRun(km: km)
            now += km * 360
            store.tick()
            try? await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(CityStamp.text(for: store.state.runs[1]) == ("ON THE WAY TO", "Toronto"))
        XCTAssertTrue(CityStamp.text(for: store.state.runs[0]) == ("VIRTUALLY NEAR", "Toronto"))
        XCTAssertEqual(CityStamp.city(for: store.state.runs[0])?.id, "toronto")
    }

    func testAnotherTownWithTheSameNameDoesNotGetTheCityStamp() {
        // This session ends near Guelph, hundreds of kilometres from Vancouver.
        XCTAssertNil(CityStamp.city(for: record(endPlace: "Vancouver")))
    }
}
