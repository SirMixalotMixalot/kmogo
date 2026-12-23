import SwiftUI
import XCTest
@testable import Roam

@MainActor
final class StudyTotalsTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Toronto")!
        calendar.firstWeekday = 2
        return calendar
    }()

    private func date(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: text)!
    }

    private func run(_ start: String, minutes: Double) -> RunRecord {
        RunRecord(startDate: date(start), endDate: date(start) + minutes * 60, plannedKm: 5, distanceKm: 5, paceSecPerKm: 360,
                  path: [], legFrom: "A", legTo: "B", completed: true, distractions: 0, coins: 0)
    }

    private func minutes(_ runs: [RunRecord], _ period: StudyPeriod, _ now: String) -> [Double] {
        StudyTotals.recent(runs, period: period, now: date(now), calendar: calendar).map { ($0.seconds / 60).rounded() }
    }

    func testDaysIncludeEmptyOnesAndSplitSessionsAtMidnight() {
        let runs = [run("2026-12-23 09:00", minutes: 30), run("2026-12-23 14:00", minutes: 45),
                    run("2026-12-21 23:40", minutes: 60), run("2026-12-10 12:00", minutes: 500)]
        XCTAssertEqual(minutes(runs, .day, "2026-12-23 20:00"), [0, 0, 0, 0, 20, 40, 75])
    }

    func testWeeksStartOnMondayAndMonthsFollowTheCalendar() {
        // 21 December 2026 is a Monday.
        let runs = [run("2026-12-20 23:30", minutes: 60), run("2026-12-23 09:00", minutes: 30), run("2026-11-30 23:00", minutes: 120)]
        XCTAssertEqual(minutes(runs, .week, "2026-12-23 20:00"), [0, 0, 0, 0, 120, 0, 30, 60])
        XCTAssertEqual(minutes(runs, .month, "2026-12-23 20:00"), [0, 0, 0, 0, 60, 150])
    }

    func testClockChangesDoNotLoseOrInventStudyTime() {
        // Toronto's clocks go forward at 2:00 on 14 March 2027.
        let runs = [run("2027-03-14 00:30", minutes: 180)]
        XCTAssertEqual(minutes(runs, .day, "2027-03-14 20:00").last, 180)
        XCTAssertEqual(minutes(runs, .day, "2027-03-15 20:00").suffix(2), [180, 0])
    }

    func testCheatRunsNeverCount() {
        var cheat = run("2026-12-23 09:00", minutes: 300)
        cheat.cheated = true
        let runs = [cheat, run("2026-12-23 15:00", minutes: 30)]
        for period in StudyPeriod.allCases { XCTAssertEqual(minutes(runs, period, "2026-12-23 20:00").last, 30) }
        XCTAssertEqual(StudyTotals.current([cheat], period: .day, now: date("2026-12-23 20:00"), calendar: calendar), 0)
    }

    func testEmptyPeriodsReadAsMinutes() {
        XCTAssertEqual(StudyTotals.text(0), "0 min")
        XCTAssertEqual(StudyTotals.text(5_400), "1h 30m")
    }

    private func sampleRuns(_ now: Date) -> [RunRecord] {
        (0..<150).map { day -> RunRecord in
            var record = run("2026-12-23 09:00", minutes: 0)
            record.startDate = Calendar.current.startOfDay(for: now.addingTimeInterval(Double(-day) * 86_400)).addingTimeInterval(-3_600 * 5)
            record.endDate = record.startDate.addingTimeInterval(Double((day * 37) % 170) * 60)
            return record
        }
    }

    /// Labels under the bars used to run into each other above the default text size.
    func testChartLabelsAtLargerTextSizes() async throws {
        let now = Date(), runs = sampleRuns(now)
        for (size, width) in [(DynamicTypeSize.large, 320.0), (.xLarge, 393), (.xxxLarge, 320), (.accessibility3, 393), (.accessibility5, 320)] {
            try await snapshot("chart-\(size)", size: CGSize(width: width, height: 1900)) {
                VStack(spacing: 24) {
                    ForEach(StudyPeriod.allCases) { StudyTotalsView(runs: runs, now: now, period: $0) }
                }.padding(24).dynamicTypeSize(size)
            }
        }
    }

    func testChartRenderingProof() async throws {
        let now = Date()
        let runs = sampleRuns(now)
        for dark in [false, true] {
            let content = VStack(spacing: 24) {
                ForEach(StudyPeriod.allCases) { StudyTotalsView(runs: runs, now: now, period: $0) }
            }.padding(24).frame(width: 390, height: 1080).background(dark ? .black : .white).environment(\.colorScheme, dark ? .dark : .light)
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.rootViewController = UIHostingController(rootView: content)
            window.overrideUserInterfaceStyle = dark ? .dark : .light
            window.frame = CGRect(x: 0, y: 0, width: 390, height: 1080)
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            try await Task.sleep(for: .milliseconds(400))
            let attachment = XCTAttachment(image: UIGraphicsImageRenderer(size: window.bounds.size).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            })
            attachment.name = "study-totals-\(dark ? "dark" : "light")"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
