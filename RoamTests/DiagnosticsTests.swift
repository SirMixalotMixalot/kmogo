import MapKit
import MetricKit
import Supabase
import XCTest
@testable import Roam

@MainActor
final class DiagnosticsTests: XCTestCase {
    private let secret = "runner@example.com token=abc123 biology-midterm roam://group?key=private 43.4643,-80.5204"
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var fileURL: URL!

    override func setUp() async throws {
        fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        Diagnostics.shared.clear()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: fileURL)
        Diagnostics.shared.clear()
    }

    private func response(_ status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: URL(string: "https://roam.test/?q=private")!, statusCode: status,
                        httpVersion: nil, headerFields: nil)!
    }

    private func authError(_ code: ErrorCode, status: Int = 400) -> AuthError {
        .api(message: secret, errorCode: code, underlyingData: Data(secret.utf8), underlyingResponse: response(status))
    }

    func testErrorsBecomeCoarseReasonsWithoutTheirText() throws {
        struct Leaky: LocalizedError { let errorDescription: String? }
        let cases: [(Error, DiagnosticReason)] = [
            (authError(.invalidCredentials), .invalidCredentials),
            (authError(.sessionExpired, status: 401), .sessionEnded),
            (authError(ErrorCode(secret)), .rejected),
            (authError(ErrorCode(secret), status: 503), .server),
            (AuthError.weakPassword(message: secret, reasons: [secret]), .weakPassword),
            (AuthError.pkceGrantCodeExchange(message: secret, error: secret, code: secret), .invalidLink),
            (PostgrestError(details: secret, hint: secret, code: "42501", message: secret), .notAllowed),
            (PostgrestError(details: secret, hint: secret, code: "PGRST202", message: secret), .backendMismatch),
            (PostgrestError(details: secret, hint: secret, code: secret, message: secret), .server),
            (HTTPError(data: Data(secret.utf8), response: response(500)), .server),
            (URLError(.timedOut, userInfo: [NSURLErrorFailingURLStringErrorKey: secret]), .unreachable),
            (DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: secret)), .unreadableData),
            (CocoaError(.fileWriteOutOfSpace, userInfo: [NSFilePathErrorKey: secret]), .storage),
            (MKError(.directionsNotFound, userInfo: [NSLocalizedDescriptionKey: secret]), .noRoute),
            (MKError(.serverFailure, userInfo: ["MKDirectionsErrorCode": 16]), .noRoute),
            (MKError(.serverFailure, userInfo: [NSLocalizedDescriptionKey: secret]), .server),
            (Leaky(errorDescription: secret), .unexpected)
        ]
        let diagnostics = Diagnostics(fileURL: fileURL)
        for (error, reason) in cases {
            let found = try XCTUnwrap(DiagnosticReason(error))
            XCTAssertEqual(found, reason)
            diagnostics.add(.signIn, found, at: start)
        }
        let stored = try String(contentsOf: fileURL, encoding: .utf8)
        for text in [stored, diagnostics.report()] {
            for word in secret.split(separator: " ").map(String.init) + ["example.com", "private", "abc123"] {
                XCTAssertFalse(text.contains(word), "\(word) leaked")
            }
        }
    }

    func testCancellationsAndBeingOfflineAreNotRecorded() {
        let offline = URLError(.notConnectedToInternet)
        for error: Error in [CancellationError(), URLError(.cancelled), offline, URLError(.networkConnectionLost),
                             AuthError.refreshDiscarded, MKError(.serverFailure, userInfo: [NSUnderlyingErrorKey: offline])] {
            Diagnostics.record(.refreshAccount, error)
        }
        XCTAssertTrue(Diagnostics.shared.entries.isEmpty)
    }

    func testRepeatsShareAnEntryUntilAnHourHasPassed() {
        let diagnostics = Diagnostics(fileURL: nil)
        diagnostics.add(.refreshAccount, .server, at: start)
        diagnostics.add(.crewUpdate, .server, at: start + 5)
        diagnostics.add(.refreshAccount, .server, at: start + 15)
        XCTAssertEqual(diagnostics.entries.map(\.operation), [.crewUpdate, .refreshAccount])
        XCTAssertEqual(diagnostics.entries.last?.count, 2)
        XCTAssertEqual(diagnostics.entries.last?.first, start)
        diagnostics.add(.refreshAccount, .server, at: start + 15 + Diagnostics.repeatWindow)
        XCTAssertEqual(diagnostics.entries.map(\.count), [1, 2, 1])
    }

    func testListIsCappedKeepsTheNewestAndSurvivesRelaunch() {
        let diagnostics = Diagnostics(fileURL: fileURL)
        for index in 0..<(Diagnostics.maxEntries + 20) {
            diagnostics.add(.findRoute, .noRoute, at: start + Double(index) * Diagnostics.repeatWindow)
        }
        for index in 0..<(Diagnostics.maxCrashes + 5) {
            diagnostics.add(CrashNote(kind: .crash, reported: start, signal: index))
        }
        XCTAssertEqual(diagnostics.entries.count, Diagnostics.maxEntries)
        XCTAssertEqual(diagnostics.entries.first?.last, start + 20 * Diagnostics.repeatWindow)
        XCTAssertEqual(diagnostics.crashes.count, Diagnostics.maxCrashes)
        XCTAssertEqual(diagnostics.crashes.last?.signal, Diagnostics.maxCrashes + 4)
        let relaunched = Diagnostics(fileURL: fileURL)
        XCTAssertEqual(relaunched.entries, diagnostics.entries)
        XCTAssertEqual(relaunched.crashes, diagnostics.crashes)
        relaunched.clear()
        XCTAssertTrue(Diagnostics(fileURL: fileURL).entries.isEmpty)
    }

    func testCorruptOrEditedFilesAreDroppedAndRecordingContinues() throws {
        let edited = """
        {"entries":[{"operation":"signIn","reason":"\(secret)","first":0,"last":0,"count":1}],"crashes":[]}
        """
        for contents in ["not json", "", "{}", edited] {
            try Data(contents.utf8).write(to: fileURL)
            let diagnostics = Diagnostics(fileURL: fileURL)
            XCTAssertTrue(diagnostics.entries.isEmpty)
            XCTAssertFalse(diagnostics.report().contains("runner@example.com"))
            diagnostics.add(.signIn, .server)
            XCTAssertEqual(Diagnostics(fileURL: fileURL).entries.count, 1)
        }
    }

    func testCrashNotesKeepNumbersAndDropText() throws {
        let diagnostics = Diagnostics(fileURL: fileURL)
        diagnostics.didReceive([FakePayload()])
        XCTAssertEqual(diagnostics.crashes, [
            CrashNote(kind: .crash, reported: start, build: 29, signal: 11, exceptionType: 1),
            CrashNote(kind: .hang, reported: start, build: 29, hangSeconds: 2.5)
        ])
        XCTAssertTrue(diagnostics.report().contains("crash, build 29, signal 11, exception 1"))
        XCTAssertFalse(try String(contentsOf: fileURL, encoding: .utf8).contains("private"))
        XCTAssertFalse(diagnostics.report().contains("private"))
    }

    func testAnUnreadableJourneyFileIsRecorded() throws {
        try Data("not json".utf8).write(to: fileURL)
        _ = AppStore(fileURL: fileURL, notificationsEnabled: false)
        XCTAssertEqual(Diagnostics.shared.entries.map(\.operation), [.openJourney])
        XCTAssertEqual(Diagnostics.shared.entries.map(\.reason), [.unreadableData])
    }

    func testARefusedCrewJoinIsRecorded() async {
        let secret = secret
        let crew = GroupRunStore(send: { _ in throw PostgrestError(code: "22023", message: secret) })
        let invite = GroupInvite(id: UUID().uuidString, host: "Alice", start: start, km: 5, paceSecPerKm: 360,
                                 token: "0123456789abcdef0123456789abcdef")
        await crew.join(invite, userID: UUID(), origin: "Waterloo", destination: "Toronto")
        XCTAssertEqual(Diagnostics.shared.entries.map(\.operation), [.crewJoin])
        XCTAssertEqual(Diagnostics.shared.entries.map(\.reason), [.rejected])
    }
}

private final class FakeMetaData: MXMetaData {
    override var applicationBuildVersion: String { "29" }
}

private final class FakeCrash: MXCrashDiagnostic {
    override var metaData: MXMetaData { FakeMetaData() }
    override var signal: NSNumber? { 11 }
    override var exceptionType: NSNumber? { 1 }
    override var terminationReason: String? { "private termination text" }
}

private final class FakeHang: MXHangDiagnostic {
    override var metaData: MXMetaData { FakeMetaData() }
    override var hangDuration: Measurement<UnitDuration> { .init(value: 2_500, unit: .milliseconds) }
}

private final class FakePayload: MXDiagnosticPayload {
    override var crashDiagnostics: [MXCrashDiagnostic]? { [FakeCrash()] }
    override var hangDiagnostics: [MXHangDiagnostic]? { [FakeHang()] }
    override var timeStampEnd: Date { Date(timeIntervalSince1970: 1_800_000_000) }
}
