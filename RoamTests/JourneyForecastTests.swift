import XCTest
@testable import Roam

final class JourneyForecastTests: XCTestCase {
    /// Newest first, one a day.
    private func runs(_ minutes: [Double]) -> [RunRecord] {
        minutes.enumerated().map { index, length in
            let start = Date(timeIntervalSince1970: 1_800_000_000 - Double(index) * 86_400)
            return RunRecord(startDate: start, endDate: start + length * 60, plannedKm: 5, distanceKm: 5, paceSecPerKm: 360,
                             path: [], legFrom: "A", legTo: "B", completed: true, distractions: 0, coins: 0)
        }
    }

    private func line(_ km: Double, _ minutes: [Double], to city: String? = "Hamilton", pace: Int = 360) -> String? {
        JourneyForecast.line(remainingKm: km, to: city, pace: pace, runs: runs(minutes))
    }

    func testCountsSessionsOfTheUsualLength() {
        XCTAssertEqual(line(60, [60, 58, 62]), "60 km to Hamilton, about 6 more 1h sessions")
        XCTAssertEqual(line(60, [25, 25, 25]), "60 km to Hamilton, about 15 more 25-min sessions")
        XCTAssertEqual(line(10.5, [60]), "10 km to Hamilton, about 2 more 1h sessions")
    }

    func testUsualLengthIgnoresOldSessionsOutliersAndFalseStarts() {
        XCTAssertEqual(JourneyForecast.usualSession(runs([30, 1, 30, 480, 30, 30, 90, 90, 90])), 1800)
        XCTAssertNil(JourneyForecast.usualSession(runs([1, 2])))
        XCTAssertNil(JourneyForecast.usualSession([]))
    }

    func testUsualLengthIgnoresCheatRuns() {
        var all = runs([240, 240, 240, 30, 30])
        for i in 0..<3 { all[i].cheated = true }
        XCTAssertEqual(JourneyForecast.usualSession(all), 1800)
        XCTAssertNil(JourneyForecast.usualSession(Array(all.prefix(3))))
    }

    func testTinyAndHugeDistancesReadAsStudyTime() {
        XCTAssertEqual(line(3.2, [60]), "3.2 km to Hamilton, about 20 min of study")
        XCTAssertEqual(line(0.06, [60]), "0.1 km to Hamilton, about 1 min of study")
        XCTAssertEqual(line(3400, [60], to: "Vancouver"), "3400 km to Vancouver, about 340h of study")
        XCTAssertEqual(line(60, []), "60 km to Hamilton, about 6h of study")
    }

    func testNothingToSayWithoutADestinationOrDistance() {
        XCTAssertNil(line(60, [60], to: nil))
        XCTAssertNil(line(0, [60]))
        XCTAssertNil(line(.infinity, [60]))
    }
}
