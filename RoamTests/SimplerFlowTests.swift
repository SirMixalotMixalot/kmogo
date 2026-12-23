import SwiftUI
import XCTest
@testable import Roam

/// One name, four tabs, lengths in minutes and a first session that's a tap away.
@MainActor
final class SimplerFlowTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func store(file: URL? = nil, usable: Bool = true) -> AppStore {
        AppStore(fileURL: file, routeProvider: { a, b in
            usable ? RouteResult(path: [a, b], km: 100, mode: .foot) : RouteResult(path: [], km: 0, mode: .greatCircle)
        }, placeNamer: { _ in nil }, notificationsEnabled: false)
    }

    // MARK: - One name

    func testOnlyTheUsernameIsEverShown() throws {
        let file = folder.appendingPathComponent("save.json")
        let first = store(file: file)
        first.completeOnboarding(name: "juicysnail", home: Cities.waterloo, pace: 360)
        XCTAssertEqual(first.shownName, "Guest", "An old nickname is not a second name")

        let me = UUID(), other = UUID()
        try first.useAccount(me)
        first.publicUsername = "patrick"
        XCTAssertEqual(first.shownName, "@patrick")

        try first.useAccount(other)
        XCTAssertFalse(first.shownName.contains("patrick"), "Another account never borrows the last one's name")
        try first.useAccount(me)
        XCTAssertEqual(first.shownName, "@patrick", "Saved with the account, so it shows without a connection")
        try first.useAccount(nil)
        XCTAssertEqual(first.shownName, "Guest")
    }

    // MARK: - First session

    func testSetupHeadsForTheClosestCity() async throws {
        let store = store()
        store.completeOnboarding(name: "", home: Cities.waterloo, pace: 360)
        await store.chooseFirstDestination()
        let leg = try XCTUnwrap(store.state.currentLeg)
        XCTAssertEqual(leg.from.id, Cities.waterloo.id)
        let closest = Cities.all.filter { $0.id != Cities.waterloo.id }
            .map { Geo.distanceKm(Cities.waterloo.coordinate, $0.coordinate) }.min()
        XCTAssertEqual(Geo.distanceKm(Cities.waterloo.coordinate, leg.to.coordinate), closest)

        store.startRun(km: 7.5)
        XCTAssertNotNil(store.state.activeRun)
        XCTAssertNil(store.goalPromptRunID, "Nothing covers the first timer")
    }

    func testSetupWithoutAConnectionAsksInsteadOfShowingAnError() async {
        let store = store(usable: false)
        store.completeOnboarding(name: "", home: Cities.waterloo, pace: 360)
        await store.chooseFirstDestination()
        XCTAssertNil(store.state.currentLeg)
        XCTAssertNil(store.routeError)
    }

    func testAChosenDestinationIsNeverReplaced() async {
        let store = store()
        store.completeOnboarding(name: "", home: Cities.waterloo, pace: 360)
        await store.setDestination(Cities.city(id: "montreal")!)
        await store.chooseFirstDestination()
        XCTAssertEqual(store.state.currentLeg?.to.id, "montreal")
    }

    // MARK: - Lengths

    func testSavedDistancesBecomeTheSameStudyTime() {
        func kept(_ preset: RunPreset, pace: Int = 360, custom: Double = 60) -> (preset: RunPreset, minutes: Double) {
            RunLengthPreferences.inMinutes(preset, customMinutes: custom, pace: pace)
        }
        XCTAssertEqual(kept(.tenK).preset, .sixty)
        XCTAssertEqual(kept(.fiveK).preset, .custom)
        XCTAssertEqual(kept(.fiveK).minutes, 30)
        XCTAssertEqual(kept(.marathon).minutes, 255)
        XCTAssertEqual(kept(.oneK, pace: 240).minutes, 10, "Never shorter than the slider allows")
        for choice in RunPreset.studyChoices {
            XCTAssertEqual(kept(choice, custom: 75).preset, choice)
            XCTAssertEqual(kept(choice, custom: 75).minutes, 75)
        }
    }

    func testEveryStudyChoiceIsATimeAtAnyPace() {
        for (choice, minutes) in [(RunPreset.twentyFive, 25.0), (.fortyFive, 45), (.sixty, 60), (.ninety, 90), (.custom, 75)] {
            for pace in [240, 360, 540] {
                XCTAssertEqual(choice.km(pace: pace, customMinutes: 75) * Double(pace), minutes * 60, accuracy: 0.001)
            }
        }
    }

    func testPlusOnTravelSpeedGoesFurther() {
        XCTAssertEqual(PacePicker.speed(360), 420)
        for pace in stride(from: 240, through: 540, by: 15) {
            XCTAssertEqual(PacePicker.speed(PacePicker.speed(pace)), pace)
            XCTAssertTrue((240...540).contains(PacePicker.speed(pace)))
        }
        XCTAssertLessThan(PacePicker.speed(PacePicker.speed(360) + 15), 360, "Fewer seconds per km, so further in 30 minutes")
    }

    // MARK: - Colours

    func testTextColoursAreReadableInBothAppearances() {
        func luminance(_ color: UIColor) -> Double {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
            color.getRed(&r, green: &g, blue: &b, alpha: nil)
            func linear(_ v: CGFloat) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        }
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            for ink in [Theme.accent, Theme.friend, Theme.success, Theme.danger] {
                for paper in [Theme.page, Theme.card, Theme.accentSoft] {
                    let a = luminance(UIColor(ink).resolvedColor(with: traits)), b = luminance(UIColor(paper).resolvedColor(with: traits))
                    XCTAssertGreaterThanOrEqual((max(a, b) + 0.05) / (min(a, b) + 0.05), 4.5, "\(ink) on \(paper), \(style.rawValue)")
                }
            }
        }
    }

    // MARK: - Pictures

    func testEveryMainScreenRendering() async throws {
        let store = store()
        store.completeOnboarding(name: "", home: Cities.waterloo, pace: 360)
        await store.setDestination(Cities.city(id: "toronto")!)
        store.startRun(km: 5)
        store.finishRun(completed: true)
        store.finishedRunID = nil
        for look in SnapshotLook.allCases {
            func picture(_ name: String, _ view: some View) async throws {
                try await snapshot(name, look, wait: 1.2) {
                    TabView { view.tabItem { Label("Tab", systemImage: "circle") } }
                        .tint(Theme.accent).environment(store).environment(AccountStore()).environment(GroupRunStore())
                }
            }
            try await picture("main-study", StudyView())
            try await picture("main-journey", JourneyView())
            try await picture("main-friends", FriendsView())
            try await picture("main-you", YouView())
            try await picture("main-cities", CitiesView())
            try await picture("main-settings", SettingsView())
            try await picture("main-tickets", ShopView())
            try await picture("main-photo", NavigationStack { RunnerAvatarPicker() })
            try await picture("main-setup", OnboardingView())
        }
    }
}
