import XCTest
import SwiftUI
import ImageIO
import UIKit
@testable import Roam

@MainActor
final class RunnerAvatarTests: XCTestCase {
    private func makeStore() -> AppStore {
        let store = AppStore(fileURL: nil, routeProvider: { a, b in
            RouteResult(path: [a, b], km: 100, mode: .foot)
        }, notificationsEnabled: false)
        store.completeOnboarding(name: "Runner", home: Cities.waterloo, pace: 360)
        return store
    }

    private func pixels(_ view: some View) throws -> Data {
        let renderer = ImageRenderer(content: view.frame(width: 60, height: 60))
        renderer.scale = 2
        return try XCTUnwrap(renderer.uiImage?.pngData())
    }

    func testEveryIconExistsAndHasItsOwnName() {
        for icon in RunnerIcon.allCases { XCTAssertNotNil(UIImage(systemName: icon.symbol), icon.symbol) }
        XCTAssertEqual(Set(RunnerIcon.allCases.map(\.label)).count, RunnerIcon.allCases.count)
    }

    func testAChosenIconIsSavedAndUnknownOrMissingOnesFallBackToTheRunner() throws {
        let store = makeStore()
        XCTAssertEqual(store.state.profile?.icon, .runner)
        store.updateProfile { $0.runnerIcon = RunnerIcon.tortoise.rawValue }
        let restored = try JSONDecoder().decode(GameState.self, from: JSONEncoder().encode(store.state))
        XCTAssertEqual(restored.profile?.icon, .tortoise)
        let old = Data(#"{"name":"R","paceSecPerKm":360,"homeCityID":"waterloo","strictMode":false}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(Profile.self, from: old).icon, .runner)
        var newer = try JSONDecoder().decode(Profile.self, from: old)
        newer.runnerIcon = "hoverboard"
        XCTAssertEqual(newer.icon, .runner)
    }

    func testPhotosBecomeSmallSquaresWithoutLocationDetails() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let wide = UIGraphicsImageRenderer(size: CGSize(width: 1600, height: 800), format: format).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 1600, height: 800))
            UIColor.blue.setFill(); context.fill(CGRect(x: 600, y: 0, width: 400, height: 800))
        }
        let original = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(original, "public.jpeg" as CFString, 1, nil))
        let gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: 43.4, kCGImagePropertyGPSLatitudeRef: "N"]
        CGImageDestinationAddImage(destination, try XCTUnwrap(wide.cgImage), [kCGImagePropertyGPSDictionary: gps] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        func hasLocation(_ data: Data) throws -> Bool {
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            return (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])?[kCGImagePropertyGPSDictionary] != nil
        }
        XCTAssertTrue(try hasLocation(original as Data), "The test photo must start with a location")

        let photo = try XCTUnwrap(AvatarPhoto.prepare(original as Data))
        XCTAssertFalse(try hasLocation(photo))
        XCTAssertLessThan(photo.count, 60_000)
        let image = try XCTUnwrap(UIImage(data: photo)?.cgImage)
        XCTAssertEqual([image.width, image.height], [AvatarPhoto.side, AvatarPhoto.side])
        XCTAssertNil(AvatarPhoto.prepare(Data("not a photo".utf8)))
    }

    func testAPhotoReplacesTheIconAndRemovingItBringsTheIconBack() throws {
        let store = makeStore()
        store.updateProfile { $0.runnerIcon = RunnerIcon.hare.rawValue }
        let hare = try pixels(RunnerDot(size: 48).environment(store))
        let green = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 300)).jpegData(withCompressionQuality: 0.9) {
            UIColor.green.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 300, height: 300))
        }
        store.updateProfile { $0.photo = AvatarPhoto.prepare(green) }
        XCTAssertNotNil(store.state.profile?.photo)
        XCTAssertNotEqual(hare, try pixels(RunnerDot(size: 48).environment(store)))
        store.updateProfile { $0.photo = Data("damaged".utf8) }
        XCTAssertEqual(hare, try pixels(RunnerDot(size: 48).environment(store)), "A damaged photo falls back to the icon")
        store.updateProfile { $0.photo = nil }
        XCTAssertEqual(hare, try pixels(RunnerDot(size: 48).environment(store)))
    }

    func testTheMarkerDrawnOnMapsFollowsTheChoice() throws {
        let store = makeStore()
        let before = try pixels(RunnerDot(size: 48).environment(store))
        XCTAssertEqual(before, try pixels(RunnerDot(size: 48)), "Without a store it draws the default")
        store.updateProfile { $0.runnerIcon = RunnerIcon.book.rawValue }
        XCTAssertNotEqual(before, try pixels(RunnerDot(size: 48).environment(store)))
    }
}
