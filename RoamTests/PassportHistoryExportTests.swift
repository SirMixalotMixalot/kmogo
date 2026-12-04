import XCTest
import SwiftUI
@testable import Roam

@MainActor
final class PassportHistoryExportTests: XCTestCase {
    private func record(day: Int = 1, completed: Bool = true, host: String? = nil) -> RunRecord {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 12))!
        return RunRecord(startDate: date, endDate: date + 1500, plannedKm: 5,
            distanceKm: 1500.0 / 360, paceSecPerKm: 360,
            path: [Coordinate(lat: 43.46, lon: -80.52), Coordinate(lat: 43.49, lon: -80.50), Coordinate(lat: 43.52, lon: -80.4)],
            legFrom: "Waterloo", legTo: "Toronto", completed: completed, groupHost: host,
            distractions: 0, coins: 50, studyGoal: "Private assignment")
    }

    private func sampleImage() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10)).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        }
    }

    func testHistorySortsSavedDatesAndFiltersCompletedAndEarlySessions() {
        let early = record(day: 2, completed: false)
        let completed = record(day: 1)
        let group = record(day: 3, host: "Rita")
        let all = SessionHistory.sections([completed, early, group]).flatMap(\.runs)
        XCTAssertEqual(all.map(\.id), [group.id, early.id, completed.id])
        XCTAssertEqual(SessionHistory.sections(all, filter: .completed).flatMap(\.runs).count, 2)
        XCTAssertEqual(SessionHistory.sections(all, filter: .endedEarly).flatMap(\.runs).first?.id, early.id)
    }

    func testHistorySearchFindsRoutesAndHostsWithoutSearchingPrivateGoals() {
        let run = record(host: "Mikayla")
        XCTAssertEqual(SessionHistory.sections([run], query: "TORONTO").first?.runs.count, 1)
        XCTAssertEqual(SessionHistory.sections([run], query: "mikayla").first?.runs.count, 1)
        XCTAssertTrue(SessionHistory.sections([run], query: "Private assignment").isEmpty)
    }

    func testHistoryKeepsMonthGroupsAndEmptyResultsSeparate() {
        let first = record()
        var previous = first
        previous.id = UUID()
        previous.startDate -= 40 * 86400
        previous.endDate -= 40 * 86400
        let grouped = SessionHistory.sections([previous, first])
        XCTAssertEqual(grouped.count, 2)
        XCTAssertGreaterThan(grouped[0].month, grouped[1].month)
        XCTAssertTrue(SessionHistory.sections([first], query: "no matching route").isEmpty)
        XCTAssertTrue(SessionHistory.sections([]).isEmpty)
    }

    func testOldSessionSurvivesReopenAndGeneratesANewPNGFromItsSavedData() async throws {
        let original = record(completed: false, host: "Rita")
        let restored = try JSONDecoder().decode(RunRecord.self, from: JSONEncoder().encode(original))
        let exporter = RecapExportStore(map: { _ in XCTFail("Route export must not request a map"); return nil })
        await exporter.load(RecapRenderRequest(record: restored, style: .route))
        let result = try XCTUnwrap(exporter.result)
        XCTAssertEqual(Array(result.data.prefix(8)), [137,80,78,71,13,10,26,10])
        let decoded = try XCTUnwrap(UIImage(data: result.data)?.cgImage)
        XCTAssertEqual(decoded.width, 1080)
        XCTAssertEqual(decoded.height, 1920)
        XCTAssertEqual(restored.path, original.path)
        XCTAssertEqual(restored.duration, 1500)
        XCTAssertEqual(restored.distanceKm, original.distanceKm)
        XCTAssertTrue(result.filename.contains(String(original.id.uuidString.prefix(8)).lowercased()))
        XCTAssertTrue(result.filename.hasSuffix(".png"))
    }

    func testStickerPNGReallyHasTransparentCornersAndRouteHasBackground() async throws {
        let exporter = RecapExportStore()
        for style in [ShareStyle.sticker, .route] {
            await exporter.load(RecapRenderRequest(record: record(), style: style))
            let data = try XCTUnwrap(exporter.result?.data)
            let image = try XCTUnwrap(UIImage(data: data)?.cgImage)
            let corner = try XCTUnwrap(image.cropping(to: CGRect(x: 0, y: 0, width: 1, height: 1)))
            var pixel = [UInt8](repeating: 0, count: 4)
            try pixel.withUnsafeMutableBytes { bytes in
                let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                    bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(corner, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            XCTAssertEqual(pixel[3], style == .sticker ? 0 : 255)
        }
    }

    func testMapFailureOffersOfflineStylesWithoutExportingAFakeMap() async {
        let exporter = RecapExportStore(map: { _ in nil })
        let run = record()
        await exporter.load(RecapRenderRequest(record: run, style: .map))
        XCTAssertNil(exporter.result)
        XCTAssertTrue(exporter.errorMessage?.contains("offline") == true)
        await exporter.load(RecapRenderRequest(record: run, style: .route))
        XCTAssertNotNil(exporter.result)
        XCTAssertNil(exporter.errorMessage)
    }

    func testSessionWithoutRouteStillExportsStatsButMapRequiresRoute() async {
        var run = record()
        run.path = []
        var calls = 0
        let exporter = RecapExportStore(map: { _ in calls += 1; return self.sampleImage() })
        await exporter.load(RecapRenderRequest(record: run, style: .map))
        XCTAssertNil(exporter.result)
        XCTAssertNotNil(exporter.errorMessage)
        XCTAssertEqual(calls, 0)
        await exporter.load(RecapRenderRequest(record: run, style: .sticker))
        XCTAssertNotNil(exporter.result)
    }

    func testSlowMapCannotReplaceTheNewlySelectedStickerPNG() async throws {
        let started = expectation(description: "Map request started")
        var continuation: CheckedContinuation<UIImage?, Never>?
        let exporter = RecapExportStore(map: { _ in
            await withCheckedContinuation { continuation = $0; started.fulfill() }
        })
        let run = record()
        let pending = Task { await exporter.load(RecapRenderRequest(record: run, style: .map)) }
        await fulfillment(of: [started], timeout: 2)
        await exporter.load(RecapRenderRequest(record: run, style: .sticker))
        let expected = try XCTUnwrap(exporter.result?.data)
        continuation?.resume(returning: sampleImage())
        await pending.value
        XCTAssertEqual(exporter.result?.data, expected)
        XCTAssertTrue(exporter.result?.filename.contains("sticker") == true)
        XCTAssertFalse(exporter.isLoading)
    }

    func testClosingRecapDiscardsPendingMapAndExportData() async {
        let started = expectation(description: "Map request started")
        var continuation: CheckedContinuation<UIImage?, Never>?
        let exporter = RecapExportStore(map: { _ in
            await withCheckedContinuation { continuation = $0; started.fulfill() }
        })
        let run = record()
        let pending = Task { await exporter.load(RecapRenderRequest(record: run, style: .map)) }
        await fulfillment(of: [started], timeout: 2)
        exporter.cancel()
        continuation?.resume(returning: sampleImage())
        await pending.value
        XCTAssertNil(exporter.result)
        XCTAssertFalse(exporter.isLoading)
    }

    func testMapSnapshotIsReusedOnlyForTheSameSavedPath() async {
        var calls = 0
        let exporter = RecapExportStore(map: { _ in calls += 1; return self.sampleImage() })
        var run = record()
        await exporter.load(RecapRenderRequest(record: run, style: .map))
        await exporter.load(RecapRenderRequest(record: run, style: .route))
        await exporter.load(RecapRenderRequest(record: run, style: .map))
        XCTAssertEqual(calls, 1)
        run.path.append(Coordinate(lat: 44, lon: -80))
        await exporter.load(RecapRenderRequest(record: run, style: .map))
        XCTAssertEqual(calls, 2)
    }

    func testFailedImageRenderDoesNotProduceAnEmptyPNG() async {
        let exporter = RecapExportStore(render: { _, _, _ in nil })
        await exporter.load(RecapRenderRequest(record: record(), style: .route))
        XCTAssertNil(exporter.result)
        XCTAssertNotNil(exporter.errorMessage)
    }

    func testCityCollectionUsesAllKnownUniqueStampsAndIgnoresUnknownIDs() {
        let resolved = PassportCities.resolve(["waterloo", "toronto", "waterloo", "unknown-city"])
        XCTAssertEqual(resolved.map(\.id), ["waterloo", "toronto"])
        XCTAssertEqual(PassportCities.resolve(Cities.all.map(\.id)).count, Cities.all.count)
        XCTAssertTrue(PassportCities.resolve([]).isEmpty)
    }

    func testProgressPublishesCollectedCityIDsWithoutSessionHistoryOrStudyContent() throws {
        let store = AppStore(fileURL: nil, notificationsEnabled: false)
        store.completeOnboarding(name: "Student", home: Cities.waterloo, pace: 360)
        let before = store.progressSnapshot(userID: UUID(), at: .now)
        store.state.cities.append(CollectedCity(city: Cities.city(id: "toronto")!, date: .now))
        let after = store.progressSnapshot(userID: before.userID, at: .now)
        XCTAssertNotEqual(before, after)
        XCTAssertEqual(after.collectedCityIDs, ["waterloo", "toronto"])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(after)) as? [String: Any])
        XCTAssertEqual(json["city_ids"] as? [String], ["waterloo", "toronto"])
        XCTAssertNil(json["runs"])
        XCTAssertNil(json["study_goal"])
        XCTAssertNil(json["path"])
        XCTAssertNil(json["images"])
    }

    func testPrivateLegacyAndEmptyPassportsRemainDifferent() throws {
        let prefix = "\"user_id\":\"50000000-0000-4000-8000-000000000001\",\"display_name\":\"Rita\",\"username\":null"
        let legacy = try JSONDecoder().decode(FriendPassport.self, from: Data("{\(prefix)}".utf8))
        let empty = try JSONDecoder().decode(FriendPassport.self, from: Data("{\(prefix),\"city_ids\":[]}".utf8))
        XCTAssertNil(legacy.cityIDs)
        XCTAssertEqual(empty.cityIDs, [])
        XCTAssertNil(empty.username) // Legacy friends without usernames still have passports.
    }

    func testPassportAndHistoryComponentsRenderForInspection() throws {
        let passport = FriendPassport(userID: UUID(), displayName: "Rita", username: "rita",
            cityIDs: ["waterloo","guelph","toronto","kingston","ottawa","montreal","quebec"],
            studySeconds: 12_600, virtualKm: 35)
        let full = FriendPassportContent(passport: passport).padding().frame(width: 390).background(Color.white)
            .environment(\.colorScheme, .light)
        let overview = VStack(alignment: .leading, spacing: 16) {
            Text("Collected cities").font(.headline)
            PassportCityGrid(cityIDs: Cities.all.map(\.id), showsNames: false)
        }.padding().frame(width: 390).background(Color.white).environment(\.colorScheme, .light)
        let history = VStack(spacing: 20) {
            Text("Study sessions").font(.title.bold())
            StudySessionRow(run: record(day: 3, host: "Mikayla"))
            StudySessionRow(run: record(day: 2, completed: false))
        }.padding().frame(width: 390).background(Color.white).environment(\.colorScheme, .light)
        try attach(full, name: "friend-passport")
        try attach(overview, name: "all-collected-city-emojis")
        try attach(history, name: "study-session-history")
    }

    private func attach<V: View>(_ view: V, name: String) throws {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage)
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
