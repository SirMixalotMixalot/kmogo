import Foundation

// Experimental study time-lapse (KMO-121). To remove it, delete this folder and TimeLapseTests,
// then every line the compiler flags (all of them mention TimeLapse or timeLapse), the camera
// usage description in the project file and the disk space entry in PrivacyInfo.xcprivacy.

/// How often to take a frame, so any session becomes a short video.
enum TimeLapsePlan {
    static let framesPerSecond = 30
    static let minimumInterval: TimeInterval = 2
    static let shortest: TimeInterval = 0.5
    static let daysKept = 14

    /// 20 seconds of video for up to an hour of studying, rising to 30 for four hours or more.
    static func videoLength(forStudy seconds: TimeInterval) -> TimeInterval {
        20 + 10 * min(1, max(0, (seconds / 3600 - 1) / 3))
    }

    /// Seconds of study time between frames, to the nearest half second.
    static func interval(forStudy seconds: TimeInterval) -> TimeInterval {
        let frames = videoLength(forStudy: seconds) * Double(framesPerSecond)
        return max(minimumInterval, (seconds / frames * 2).rounded() / 2)
    }

    static func expiry(of clip: TimeLapseClip) -> Date {
        clip.runStart.addingTimeInterval(Double(daysKept) * 86_400)
    }
}

/// One session's time-lapse. A finished run gets a new ID, so its start time links the two.
struct TimeLapseClip: Codable, Equatable {
    var runID: UUID
    var runStart: Date
    var interval: TimeInterval
    var isDemo = false

    func belongs(to start: Date) -> Bool { abs(runStart.timeIntervalSince(start)) < 0.001 }
}

/// Where time-lapses live: a folder per account, then one per run. Nothing here is backed up or uploaded.
struct TimeLapseLibrary: Sendable {
    let root: URL

    static var standard: TimeLapseLibrary { beside(AppStore.defaultURL) }
    static func beside(_ journey: URL) -> TimeLapseLibrary {
        TimeLapseLibrary(root: journey.deletingLastPathComponent().appendingPathComponent("TimeLapses", isDirectory: true))
    }

    func folder(for account: UUID?) -> URL {
        root.appendingPathComponent(account?.uuidString.lowercased() ?? "guest", isDirectory: true)
    }

    func folder(for clip: TimeLapseClip, account: UUID?) -> URL {
        folder(for: account).appendingPathComponent(clip.runID.uuidString.lowercased(), isDirectory: true)
    }

    /// The finished video, or nil while it's still in parts.
    func video(for clip: TimeLapseClip, account: UUID?) -> URL? {
        let url = Self.video(in: folder(for: clip, account: account))
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func video(in folder: URL) -> URL { folder.appendingPathComponent("Roam time-lapse.mp4") }

    /// Recorded stretches in order. A new one starts after every interruption.
    static func parts(in folder: URL) -> [URL] {
        contents(of: folder).filter { $0.pathExtension == "mov" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func create(_ clip: TimeLapseClip, account: UUID?) throws {
        let folder = folder(for: clip, account: account)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var root = root, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
        try JSONEncoder().encode(clip).write(to: folder.appendingPathComponent("clip.json"), options: .atomic)
    }

    func clips(for account: UUID?) -> [TimeLapseClip] {
        Self.contents(of: folder(for: account)).compactMap(Self.clip(in:))
    }

    func remove(_ clip: TimeLapseClip, account: UUID?) {
        try? FileManager.default.removeItem(at: folder(for: clip, account: account))
    }

    func removeAll(for account: UUID?) {
        try? FileManager.default.removeItem(at: folder(for: account))
    }

    /// Videos follow a journey into the account that imports it. Any that can't move stay where they are.
    func move(from old: UUID?, to new: UUID) {
        let target = folder(for: new)
        try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        for clip in Self.contents(of: folder(for: old)) {
            try? FileManager.default.moveItem(at: clip, to: target.appendingPathComponent(clip.lastPathComponent, isDirectory: true))
        }
    }

    /// Deletes what has expired for anyone, and this account's clips whose run no longer exists.
    func tidy(account: UUID?, runStarts: [Date], keeping busy: Set<UUID> = [], now: Date) {
        for accountFolder in Self.contents(of: root) {
            for folder in Self.contents(of: accountFolder) {
                let clip = Self.clip(in: folder)
                if let clip, busy.contains(clip.runID) { continue }
                let isOurs = accountFolder.lastPathComponent == self.folder(for: account).lastPathComponent
                let isKept = clip.map { clip in
                    now < TimeLapsePlan.expiry(of: clip) && (!isOurs || runStarts.contains(where: clip.belongs(to:)))
                } ?? false
                if !isKept { try? FileManager.default.removeItem(at: folder) }
            }
        }
    }

    private static func clip(in folder: URL) -> TimeLapseClip? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("clip.json")) else { return nil }
        return try? JSONDecoder().decode(TimeLapseClip.self, from: data)
    }

    private static func contents(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    }
}

/// Stops a recording well before the phone runs out of room.
enum TimeLapseStorage {
    static let reserve: Int64 = 500_000_000

    static func freeSpace() -> Int64? {
        let values = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        // The first is zero in simulators.
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        return values?.volumeAvailableCapacity.map(Int64.init)
    }
}
