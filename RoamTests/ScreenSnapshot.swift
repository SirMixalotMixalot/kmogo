import SwiftUI
import XCTest

/// The appearances every changed layout is checked in.
enum SnapshotLook: String, CaseIterable {
    case light, dark, large, largest

    var scheme: UIUserInterfaceStyle { self == .dark || self == .largest ? .dark : .light }
    var type: DynamicTypeSize { self == .large ? .accessibility3 : self == .largest ? .accessibility5 : .large }
}

extension XCTestCase {
    /// Hosts a view in a real window, so UIKit-backed controls draw too, and attaches the picture.
    @MainActor @discardableResult
    func snapshot(_ name: String, _ look: SnapshotLook = .light, size: CGSize = CGSize(width: 393, height: 852),
                  wait: TimeInterval = 0.4, @ViewBuilder content: () -> some View) async throws -> UIImage {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = look.scheme
        window.rootViewController = UIHostingController(rootView: content().dynamicTypeSize(look.type))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(wait))
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "\(name)-\(look.rawValue)"
        attachment.lifetime = .keepAlways
        add(attachment)
        return image
    }

    /// Waits for a screen to change. Slow machines can take many seconds, so a fixed wait isn't reliable.
    @MainActor
    func eventually(_ what: String, timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line,
                    _ isTrue: () -> Bool) async throws {
        let limit = Date().addingTimeInterval(timeout)
        while !isTrue(), Date() < limit { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(isTrue(), "Never happened: \(what)", file: file, line: line)
    }

    /// The alert showing in a hosted screen, once its animation has settled.
    @MainActor
    func topAlert(in window: UIWindow) async throws -> UIAlertController {
        func top() -> UIViewController? {
            var top = window.rootViewController
            while let next = top?.presentedViewController { top = next }
            return top
        }
        try await Task.sleep(for: .seconds(1.5)) // An alert that was just answered needs time to go.
        try await eventually("an alert is showing") { (top() as? UIAlertController)?.isBeingPresented == false }
        return try XCTUnwrap(top() as? UIAlertController, "No alert is showing")
    }
}

extension UIAlertController {
    /// UIKit has no public way to press an alert's button from a test.
    func press(_ title: String) throws {
        typealias Handler = @convention(block) (UIAlertAction) -> Void
        let action = try XCTUnwrap(actions.first { $0.title == title })
        let handler = try XCTUnwrap(action.value(forKey: "handler").map { unsafeBitCast($0 as AnyObject, to: Handler.self) })
        dismiss(animated: false) { handler(action) }
    }
}
