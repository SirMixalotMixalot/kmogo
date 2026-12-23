import SwiftUI
import XCTest
@testable import Roam

@MainActor
final class PrimaryActionTests: XCTestCase {
    func testWhiteTextOnPrimaryButtonsMeetsContrastGuideline() {
        func luminance(_ color: UIColor) -> Double {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.getRed(&r, green: &g, blue: &b, alpha: &a)
            func linear(_ c: CGFloat) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        }
        XCTAssertGreaterThanOrEqual(1.05 / (luminance(Theme.uiAction) + 0.05), 4.5)
    }

    func testPrimaryButtonFillsItsWidthAndGrowsForLargeText() throws {
        func size(_ type: DynamicTypeSize) throws -> CGSize {
            let renderer = ImageRenderer(content: Button("Sign in or create an account") {}
                .buttonStyle(.primaryAction).frame(width: 320).environment(\.dynamicTypeSize, type))
            let image = try XCTUnwrap(renderer.uiImage)
            let attachment = XCTAttachment(image: image)
            attachment.name = "primary-button-\(type)"
            attachment.lifetime = .keepAlways
            add(attachment)
            return image.size
        }
        let regular = try size(.large)
        XCTAssertEqual(regular.width, 320, accuracy: 1)
        XCTAssertGreaterThanOrEqual(regular.height, 56)
        XCTAssertGreaterThan(try size(.accessibility3).height, regular.height)
    }

    /// Lists tint label icons with the accent colour, which would be orange on orange here.
    func testLabelIconsStayWhiteInsideAList() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: List {
            Button {} label: { Label("Add friend", systemImage: "person.badge.plus") }
                .buttonStyle(.primaryAction)
        }.tint(Theme.accent))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        RunLoop.main.run(until: Date() + 0.5)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "primary-button-in-list"
        attachment.lifetime = .keepAlways
        add(attachment)

        let cg = try XCTUnwrap(image.cgImage)
        var pixels = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        let context = try XCTUnwrap(CGContext(data: &pixels, width: cg.width, height: cg.height, bitsPerComponent: 8,
            bytesPerRow: cg.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        func count(_ red: Int, _ green: Int, _ blue: Int) -> Int {
            stride(from: 0, to: pixels.count, by: 4).filter {
                abs(Int(pixels[$0]) - red) < 14 && abs(Int(pixels[$0 + 1]) - green) < 14 && abs(Int(pixels[$0 + 2]) - blue) < 14
            }.count
        }
        XCTAssertGreaterThan(count(204, 66, 8), 5_000, "The button itself should be visible")
        XCTAssertLessThan(count(255, 107, 43), 10, "The icon took the accent colour")
    }
}
