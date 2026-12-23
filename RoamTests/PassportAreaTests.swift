import SwiftUI
import XCTest
@testable import Roam

@MainActor
final class PassportAreaTests: XCTestCase {
    func testEveryCityAppearsInExactlyOneNamedArea() {
        let grouped = CityArea.populated.flatMap(\.cities)
        XCTAssertEqual(grouped.count, Cities.all.count)
        XCTAssertEqual(Set(grouped.map(\.id)), Set(Cities.all.map(\.id)))
        XCTAssertTrue(CityArea.elsewhere.cities.isEmpty, "Give a new city's region a named area")
    }

    func testPassportAreasRender() throws {
        for scheme in [ColorScheme.light, .dark] {
            let view = PassportAreas(cityIDs: ["waterloo", "toronto", "seattle", "sf", "la"])
                .padding().frame(width: 390)
                .background(scheme == .dark ? Color.black : .white).environment(\.colorScheme, scheme)
            let image = try XCTUnwrap(ImageRenderer(content: view).uiImage)
            XCTAssertGreaterThan(image.size.height, 600)
            let attachment = XCTAttachment(image: image)
            attachment.name = "passport-areas-\(scheme)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
