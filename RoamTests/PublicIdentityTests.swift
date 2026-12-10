import XCTest
@testable import Roam

@MainActor
final class PublicIdentityTests: XCTestCase {
    func testPublicProfileIgnoresLegacyPrivateDisplayName() throws {
        let data = Data(#"{"user_id":"00000000-0000-4000-8000-000000000001","display_name":"Private Legal Name","username":"study_friend","invite_code":"00000000-0000-4000-8000-000000000002","share_progress":false}"#.utf8)
        let profile = try JSONDecoder().decode(CloudProfile.self, from: data)
        XCTAssertEqual(profile.publicName, "@study_friend")
        let legacy = try JSONDecoder().decode(CloudProfile.self, from:
            Data(String(data: data, encoding: .utf8)!.replacingOccurrences(of: "\"study_friend\"", with: "null").utf8))
        XCTAssertEqual(legacy.publicName, "Roam user")
    }

    func testPrivateNicknameNeverEntersNewGroupInvitation() throws {
        let store = AppStore(fileURL: nil, notificationsEnabled: false)
        store.completeOnboarding(name: "Private Legal Name", home: Cities.waterloo, pace: 360)
        store.publicUsername = "study_friend"
        let invite = store.createInvite(km: 5, startsIn: 60)
        XCTAssertEqual(invite.host, "@study_friend")
        XCTAssertFalse(invite.url.absoluteString.contains("Private"))
        try store.useAccount(UUID())
        XCTAssertNil(store.publicUsername)
    }

    func testVerifiedHandleCacheIsAccountScopedForOfflineUse() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("handle-cache-\(UUID()).json")
        let alice = UUID(), bob = UUID()
        let store = AppStore(fileURL: url, notificationsEnabled: false)
        defer {
            try? FileManager.default.removeItem(at: url)
            try? store.useAccount(nil)
            store.removeAccountCache(for: alice)
            store.removeAccountCache(for: bob)
        }
        try store.useAccount(alice)
        store.publicUsername = "alice"
        try store.useAccount(bob)
        XCTAssertNil(store.publicUsername)
        try store.useAccount(alice)
        XCTAssertEqual(store.publicUsername, "alice")
    }
}
