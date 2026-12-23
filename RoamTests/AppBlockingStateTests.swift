import SwiftUI
import XCTest
@testable import Roam

@MainActor
final class AppBlockingStateTests: XCTestCase {
    private var blocker: AppBlocker { .shared }
    private var saved: (Bool, Bool, Set<String>) = (true, false, [])

    override func setUp() async throws {
        saved = (blocker.enabled, blocker.demoAuthorized, blocker.demoApps)
        blocker.enabled = true
        blocker.demoAuthorized = false
        blocker.demoApps = []
    }

    override func tearDown() async throws {
        (blocker.enabled, blocker.demoAuthorized, blocker.demoApps) = saved
    }

    func testBlockingIsOnlyOnOnceAppsAreChosen() {
        XCTAssertFalse(blocker.isOn)
        blocker.demoAuthorized = true
        XCTAssertFalse(blocker.isOn, "Access alone blocks nothing")
        blocker.demoApps = ["Reddit"]
        XCTAssertTrue(blocker.isOn)
        XCTAssertEqual(blocker.selectionSummary, "1 sample app selected")
        blocker.demoApps.insert("TikTok")
        XCTAssertEqual(blocker.selectionSummary, "2 sample apps selected")
        blocker.enabled = false
        XCTAssertFalse(blocker.isOn)
    }

    func testSetupIsOfferedOnceAndNeverAfterOptingOut() {
        XCTAssertEqual(BlockingPreferences.startTap(enabled: true, isSetUp: false, alreadyOffered: false), .offerSetup)
        XCTAssertEqual(BlockingPreferences.startTap(enabled: true, isSetUp: false, alreadyOffered: true), .start)
        XCTAssertEqual(BlockingPreferences.startTap(enabled: true, isSetUp: true, alreadyOffered: false), .start)
        XCTAssertEqual(BlockingPreferences.startTap(enabled: false, isSetUp: false, alreadyOffered: false), .start)
    }

    func testTappingStartAgainWhileTheOfferOpensDoesNothing() {
        XCTAssertEqual(BlockingPreferences.startTap(enabled: true, isSetUp: false, alreadyOffered: true, offering: true), .ignore)
    }

    /// "Set up" on the first Start's alert has to open the setup, even while that alert is closing.
    func testAskingForSetupOpensIt() async throws {
        let request = SetupRequest()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: SetupHarness(request: request)
            .environment(AppStore(fileURL: nil, notificationsEnabled: false)))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(300))
        request.offering = true
        // Nobody can press a button before its alert has finished opening.
        try await eventually("the offer shows") {
            guard let alert = host.presentedViewController as? UIAlertController else { return false }
            return alert.title == "Offer" && !alert.isBeingPresented
        }
        request.offering = false
        request.requested = true
        try await eventually("the setup opens") {
            (host.presentedViewController as? UIAlertController)?.title == "Allow demo Screen Time access?"
        }
        XCTAssertFalse(request.requested)
    }

    func testBlockingControlRendering() async throws {
        let store = AppStore(fileURL: nil, notificationsEnabled: false)
        for look in SnapshotLook.allCases {
            try await snapshot("blocking-off", look) { Form { AppBlockingView() }.tint(Theme.accent).environment(store) }
        }
        blocker.demoAuthorized = true
        blocker.demoApps = ["Reddit"]
        try await snapshot("blocking-on") { Form { AppBlockingView() }.tint(Theme.accent).environment(store) }
    }
}

@Observable private final class SetupRequest {
    var offering = false
    var requested = false
}

private struct SetupHarness: View {
    @Bindable var request: SetupRequest
    var body: some View {
        AppBlockingView(setupRequested: $request.requested)
            .background { Color.clear.alert("Offer", isPresented: $request.offering) { Button("Set up") {} } }
    }
}
