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
}
