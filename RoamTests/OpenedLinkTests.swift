import SwiftUI
import XCTest
@testable import Roam

/// A link can arrive while a sheet such as Tickets is open. What it opens must still come up.
@MainActor
final class OpenedLinkTests: XCTestCase {
    @Observable final class Model {
        var sheet = false
        var opened = false
    }

    private struct Host: View {
        @Bindable var model: Model
        var body: some View {
            // The same arrangement as RootView around a tab.
            VStack { Color.clear.sheet(isPresented: $model.sheet) { Text("Tickets") } }
                .fullScreenCover(isPresented: $model.opened) { Text("Lobby") }
        }
    }

    func testALinkOpensOverAnOpenSheet() async throws {
        let model = Model()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let old = scene.windows.first { $0.isKeyWindow }
        window.rootViewController = UIHostingController(rootView: Host(model: model))
        window.makeKeyAndVisible()
        defer { window.isHidden = true; old?.makeKeyAndVisible() }
        func shown() -> UIViewController? { window.rootViewController?.presentedViewController }

        try await Task.sleep(for: .milliseconds(300))
        model.sheet = true
        try await eventually("the sheet is up") { shown()?.isBeingPresented == false }
        XCTAssertNotEqual(shown()?.modalPresentationStyle, .overFullScreen)

        await OpenSheets.close(in: window)
        model.opened = true
        try await eventually("the link's screen is up") {
            shown()?.modalPresentationStyle == .overFullScreen && shown()?.isBeingPresented == false
        }
        XCTAssertFalse(model.sheet, "The sheet's own screen knows it closed")
        XCTAssertTrue(model.opened)
    }
}
