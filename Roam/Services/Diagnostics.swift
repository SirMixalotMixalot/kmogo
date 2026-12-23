import Foundation
import MapKit
import MetricKit
import os
import Supabase

/// What Roam was doing when something failed. Events are built only from these two enums, so
/// there is no way to pass in an email, link, study goal, position or server message.
enum DiagnosticOperation: String, Codable, CaseIterable {
    case session, signIn, signUp, resendConfirmation, signOut, deleteAccount
    case requestPasswordReset, openResetLink, updatePassword
    case openJourney, saveJourney, timeLapse
    case refreshAccount, updateSharing, setUsername, friendRequest, friendSearch, friendProfile, friendPassport, weeklyBoard
    case crewCreate, crewJoin, crewUpdate, crewLeave, crewHistory
    case findRoute, openLink

    enum Area: String { case auth, storage, sync, crew, routing }

    var area: Area {
        switch self {
        case .session, .signIn, .signUp, .resendConfirmation, .signOut, .deleteAccount,
             .requestPasswordReset, .openResetLink, .updatePassword: .auth
        case .openJourney, .saveJourney, .timeLapse: .storage
        case .refreshAccount, .updateSharing, .setUsername, .friendRequest, .friendSearch,
             .friendProfile, .friendPassport, .weeklyBoard: .sync
        case .crewCreate, .crewJoin, .crewUpdate, .crewLeave, .crewHistory: .crew
        case .findRoute, .openLink: .routing
        }
    }
}

/// Why it failed, coarsely. The error itself is never stored or logged.
enum DiagnosticReason: String, Codable, CaseIterable {
    case invalidCredentials, emailNotConfirmed, accountExists, weakPassword, rateLimited
    case sessionEnded, invalidLink, notAllowed, rejected, conflict
    /// The server lacks a table or function this build calls, for example an unapplied migration.
    case backendMismatch
    case server, unreachable, insecureConnection, unreadableData, storage, noRoute, unexpected

    /// Nil for cancellations and an ordinary lost connection, which aren't worth recording.
    init?(_ error: Error) {
        switch error {
        case is CancellationError: return nil
        case let error as URLError:
            guard let reason = Self.reason(for: error) else { return nil }
            self = reason
        case let error as AuthError:
            guard let reason = Self.reason(for: error) else { return nil }
            self = reason
        case let error as PostgrestError: self = Self.reason(forDatabaseCode: error.code)
        case let error as HTTPError: self = Self.reason(forStatus: error.response.statusCode)
        case is DecodingError, is EncodingError: self = .unreadableData
        case let error as MKError:
            if let network = (error as NSError).underlyingErrors.lazy.compactMap({ $0 as? URLError }).first {
                guard let reason = Self.reason(for: network) else { return nil }
                self = reason
                return
            }
            switch error.code {
            case .directionsNotFound, .placemarkNotFound: self = .noRoute
            case .loadingThrottled: self = .rateLimited
            // MapKit also uses this code for places no road reaches, adding its own directions code.
            case .serverFailure: self = error.userInfo["MKDirectionsErrorCode"] == nil ? .server : .noRoute
            default: self = .unexpected
            }
        case is CocoaError: self = .storage
        default: self = .unexpected
        }
    }

    private static func reason(for error: URLError) -> Self? {
        switch error.code {
        case .cancelled, .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed,
             .internationalRoamingOff, .callIsActive: nil
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid: .insecureConnection
        default: .unreachable
        }
    }

    private static func reason(for error: AuthError) -> Self? {
        if case .refreshDiscarded = error { return nil } // Someone signed out mid-refresh.
        if case .pkceGrantCodeExchange = error { return .invalidLink }
        switch error.errorCode {
        case .invalidCredentials: return .invalidCredentials
        case .emailNotConfirmed: return .emailNotConfirmed
        case .emailExists, .userAlreadyExists: return .accountExists
        case .weakPassword, .samePassword: return .weakPassword
        case .overRequestRateLimit, .overEmailSendRateLimit: return .rateLimited
        case .sessionNotFound, .sessionExpired, .refreshTokenNotFound, .refreshTokenAlreadyUsed,
             .badJWT, .invalidJWT: return .sessionEnded
        case .flowStateNotFound, .flowStateExpired, .badCodeVerifier, .otpExpired: return .invalidLink
        default:
            guard case .api(_, _, _, let response) = error else { return .unexpected }
            return reason(forStatus: response.statusCode)
        }
    }

    private static func reason(forDatabaseCode code: String?) -> Self {
        switch code {
        case "42501", "PGRST302": .notAllowed
        case "PGRST301", "PGRST303": .sessionEnded
        case "22023", "P0001": .rejected // Raised by Roam's own database functions.
        case "23505": .conflict
        case "42P01", "42703", "42883", "PGRST202", "PGRST204", "PGRST205": .backendMismatch
        default: .server
        }
    }

    private static func reason(forStatus status: Int) -> Self {
        switch status {
        case 401, 403: .notAllowed
        case 409: .conflict
        case 429: .rateLimited
        case 400..<500: .rejected
        default: .server
        }
    }
}

/// Repeats of one failure share an entry, so a retry loop can't push everything else out.
struct DiagnosticEntry: Codable, Equatable {
    var operation: DiagnosticOperation
    var reason: DiagnosticReason
    var first: Date
    var last: Date
    var count = 1
}

/// The numbers from a MetricKit crash or hang. Its text fields and call stack are left out:
/// exception messages can quote app data. Xcode Organizer has the symbolicated stack.
struct CrashNote: Codable, Equatable {
    enum Kind: String, Codable { case crash, hang }
    var kind: Kind
    var reported: Date
    var build: Int?
    var signal: Int?
    var exceptionType: Int?
    var hangSeconds: Double?
}

/// Records failures to the system log and to a short list on this device. Nothing is uploaded;
/// the list leaves the phone only if someone shares it from Account → Share diagnostics.
final class Diagnostics: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = Diagnostics(fileURL: RoamApp.isTesting ? nil : defaultURL)
    static let maxEntries = 50
    static let maxCrashes = 10
    static let repeatWindow: TimeInterval = 3_600

    private struct Log: Codable {
        var entries: [DiagnosticEntry] = []
        var crashes: [CrashNote] = []
    }

    private let fileURL: URL?
    private let lock = NSLock()
    private var log = Log()

    /// Caches keeps this out of device backups.
    static var defaultURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("roam-diagnostics.json")
    }

    init(fileURL: URL?) {
        self.fileURL = fileURL
        // Unknown names fail to decode, so a damaged or edited file is dropped, never shown.
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode(Log.self, from: data) {
            log.entries = saved.entries.suffix(Self.maxEntries)
            log.crashes = saved.crashes.suffix(Self.maxCrashes)
        }
    }

    static func record(_ operation: DiagnosticOperation, _ error: Error) {
        guard !Task.isCancelled, let reason = DiagnosticReason(error) else { return }
        shared.add(operation, reason)
    }

    static func record(_ operation: DiagnosticOperation, _ reason: DiagnosticReason) {
        shared.add(operation, reason)
    }

    var entries: [DiagnosticEntry] { lock.withLock { log.entries } }
    var crashes: [CrashNote] { lock.withLock { log.crashes } }

    func add(_ operation: DiagnosticOperation, _ reason: DiagnosticReason, at now: Date = .now) {
        Self.logger(operation.area.rawValue)
            .error("\(operation.rawValue, privacy: .public) failed: \(reason.rawValue, privacy: .public)")
        change { log in
            var entry = DiagnosticEntry(operation: operation, reason: reason, first: now, last: now)
            if let index = log.entries.lastIndex(where: { $0.operation == operation && $0.reason == reason }),
               now.timeIntervalSince(log.entries[index].last) < Self.repeatWindow {
                entry = log.entries.remove(at: index)
                entry.last = now
                entry.count += 1
            }
            log.entries = (log.entries + [entry]).suffix(Self.maxEntries)
        }
    }

    func add(_ note: CrashNote) {
        Self.logger("crash").fault("\(Self.line(note), privacy: .public)")
        change { $0.crashes = ($0.crashes + [note]).suffix(Self.maxCrashes) }
    }

    func clear() { change { $0 = Log() } }

    private func change(_ edit: (inout Log) -> Void) {
        lock.withLock {
            edit(&log)
            if let fileURL { try? JSONEncoder().encode(log).write(to: fileURL, options: .atomic) }
        }
    }

    private static func logger(_ category: String) -> Logger {
        Logger(subsystem: "com.roamstudy.Roam", category: category)
    }

    // MARK: MetricKit

    func start() { MXMetricManager.shared.add(self) }

    /// iOS calls this on a background queue, usually at the launch after a crash.
    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            for crash in payload.crashDiagnostics ?? [] {
                add(CrashNote(kind: .crash, reported: payload.timeStampEnd,
                              build: Int(crash.metaData.applicationBuildVersion),
                              signal: crash.signal?.intValue, exceptionType: crash.exceptionType?.intValue))
            }
            for hang in payload.hangDiagnostics ?? [] {
                add(CrashNote(kind: .hang, reported: payload.timeStampEnd,
                              build: Int(hang.metaData.applicationBuildVersion),
                              hangSeconds: hang.hangDuration.converted(to: .seconds).value))
            }
        }
    }

    // MARK: Sharing

    func report() -> String {
        let (entries, crashes) = lock.withLock { (log.entries, log.crashes) }
        let info = Bundle.main.infoDictionary
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var lines = [
            "Roam diagnostics",
            "App \(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?")), iOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
            "", "Failures"
        ]
        lines += entries.isEmpty ? ["None recorded"] : entries.reversed().map(Self.line)
        lines += ["", "Crashes and hangs"]
        lines += crashes.isEmpty ? ["None recorded"] : crashes.reversed().map(Self.line)
        return lines.joined(separator: "\n")
    }

    private static func line(_ entry: DiagnosticEntry) -> String {
        let event = "\(entry.last.ISO8601Format()) \(entry.operation.area.rawValue).\(entry.operation.rawValue) \(entry.reason.rawValue)"
        return entry.count == 1 ? event : event + " ×\(entry.count) since \(entry.first.ISO8601Format())"
    }

    private static func line(_ note: CrashNote) -> String {
        var parts = ["\(note.reported.ISO8601Format()) \(note.kind.rawValue)"]
        if let build = note.build { parts.append("build \(build)") }
        if let signal = note.signal { parts.append("signal \(signal)") }
        if let type = note.exceptionType { parts.append("exception \(type)") }
        if let seconds = note.hangSeconds { parts.append(String(format: "%.1f s", seconds)) }
        return parts.joined(separator: ", ")
    }
}
