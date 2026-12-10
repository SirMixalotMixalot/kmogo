import XCTest
import SwiftUI
@testable import Roam

@MainActor
final class CrewHistoryTests: XCTestCase {
    private let alice = UUID()
    private let bob = UUID()
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func snapshot() -> CrewSnapshot {
        CrewSnapshot(session: CrewSession(id: UUID().uuidString, hostID: alice, hostName: "@alice",
            startsAt: start, km: 5, pace: 360), members: [
                CrewMember(userID: alice, displayName: "@alice", status: .finished, studySeconds: 1800,
                    origin: "Waterloo", destination: "Toronto", updatedAt: start + 1800),
                CrewMember(userID: bob, displayName: "@bob", status: .left, studySeconds: 600,
                    origin: "Vancouver", destination: "Whistler", updatedAt: start + 600)
            ], serverNow: start + 1800)
    }

    func testMissingFinalHeartbeatIsNotReportedAsEarlyLeave() {
        var sample = snapshot()
        sample.members[1].status = .away
        let history = CrewAttendance(sample)
        XCTAssertEqual(history.people[1].resultLabel, "Result not received")
        XCTAssertEqual(history.people[0].resultLabel, "Finished session")
        sample.members[1].status = .left
        XCTAssertEqual(CrewAttendance(sample).people[1].resultLabel, "Left early")
    }

    func testSavedFinalStatusSurvivesDelayedHeartbeatAndDifferentCrewCannotOverwriteIt() {
        let final = CrewAttendance(snapshot())
        var delayed = snapshot()
        delayed.session.id = final.sessionID
        delayed.serverNow += 10
        delayed.members[1].status = .running
        XCTAssertEqual(final.merging(CrewAttendance(delayed)).people[1].status, .left)
        delayed.session.id = UUID().uuidString
        XCTAssertEqual(final.merging(CrewAttendance(delayed)), final)
    }

    func testAttendanceSurvivesRecordPersistenceWithoutChangingActiveRunOrStudyCredit() async throws {
        let sample = snapshot()
        var now = start
        let store = AppStore(fileURL: nil, routeProvider: { a, b in
            RouteResult(path: [a, b], km: 100, mode: .foot)
        }, notificationsEnabled: false)
        try store.useAccount(alice)
        store.clock = { now }
        store.completeOnboarding(name: "Private name", home: Cities.waterloo, pace: 360)
        store.publicUsername = "alice"
        await store.setDestination(Cities.city(id: "toronto")!)
        let invite = GroupInvite(id: sample.session.id, host: "@alice", start: start, km: 5,
            paceSecPerKm: 360, token: String(repeating: "a", count: 32))
        await store.startGroupRun(invite)
        let original = try XCTUnwrap(store.state.activeRun)
        store.saveCrewAttendance(CrewAttendance(sample))
        XCTAssertEqual(store.state.activeRun, original) // Saving a roster must not trigger another pulse.
        now += 600
        store.finishRun(completed: false)
        let record = try XCTUnwrap(store.state.runs.first)
        let decoded = try JSONDecoder().decode(RunRecord.self, from: JSONEncoder().encode(record))
        XCTAssertEqual(decoded.crewAttendance?.people.count, 2)
        XCTAssertEqual(decoded.crewAttendance?.people.first(where: { $0.id == alice })?.status, .left)
        XCTAssertEqual(decoded.duration, 600)
        XCTAssertEqual(decoded.distanceKm, 600.0 / 360, accuracy: 1e-8)
        XCTAssertEqual(store.state.pendingCrewContributions?.count, 1)
        var refreshed = record
        refreshed.crewAttendance = CrewAttendance(sample)
        XCTAssertEqual(RecapRenderRequest(record: record, style: .route),
                       RecapRenderRequest(record: refreshed, style: .route))
    }

    func testAttendanceLayoutProofWithFinishedEarlyAndUnknownResults() throws {
        var sample = snapshot()
        sample.members.append(CrewMember(userID: UUID(), displayName: "@still_offline", status: .away,
            studySeconds: 900, origin: "Montréal", destination: "Québec City", updatedAt: start + 900))
        for size in [DynamicTypeSize.large, .accessibility2] {
            let view = CrewAttendanceView(attendance: CrewAttendance(sample), userID: alice)
                .padding().frame(width: 390).background(Color.white)
                .environment(\.dynamicTypeSize, size).environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.uiImage)
            let attachment = XCTAttachment(image: image)
            attachment.name = size.isAccessibilitySize ? "crew-history-large-type" : "crew-history"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
