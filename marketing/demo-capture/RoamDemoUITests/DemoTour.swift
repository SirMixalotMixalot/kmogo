import XCTest

/// Drives Roam through a real study run for the launch-video demo.
/// Prints `DEMO <event> <unix time> <x pt> <y pt>` lines; the recorder aligns them to the video.
final class DemoTour: XCTestCase {
    private var app: XCUIApplication!

    private func now() -> String { String(format: "%.3f", Date().timeIntervalSince1970) }

    private func mark(_ name: String, _ p: CGPoint = .zero) {
        print("DEMO \(name) \(now()) \(p.x) \(p.y)")
    }

    private func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    /// Taps an element's centre as a raw coordinate so the logged time is the touch time.
    private func tap(_ name: String, _ element: XCUIElement, timeout: TimeInterval = 30) {
        if !element.waitForExistence(timeout: timeout) {
            print(app.debugDescription)
            XCTFail("missing \(name)")
            return
        }
        let f = element.frame
        let p = CGPoint(x: f.midX, y: f.midY)
        let c = point(p.x, p.y)
        mark("tap:\(name)", p)
        c.tap()
    }

    /// A slow, readable scroll: drag from y0 to y1 at x.
    private func drag(_ name: String, x: CGFloat, from y0: CGFloat, to y1: CGFloat) {
        mark("drag:\(name)", CGPoint(x: x, y: y0))
        point(x, y0).press(forDuration: 0.05, thenDragTo: point(x, y1), withVelocity: 900, thenHoldForDuration: 0.15)
        mark("dragEnd:\(name)", CGPoint(x: x, y: y1))
    }

    func testTour() throws {
        app = XCUIApplication(bundleIdentifier: "com.roamstudy.Roam")
        app.launchArguments = ["-demo", "-marketing", "-warp", "60"]
        mark("launch")
        app.launch()

        let start = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Start run'")).firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 30))
        sleep(12) // map tiles + route settle
        mark("ready")
        sleep(2)

        // 1. Distance
        tap("3K", app.staticTexts["3K"])
        sleep(1)
        tap("5K", app.staticTexts["5K"])
        sleep(2)

        // 2. Scroll down to the study goal and type it
        drag("setup", x: 215, from: 760, to: 420)
        sleep(1)
        let goal = app.textFields["Study goal"].exists ? app.textFields["Study goal"] : app.textViews["Study goal"]
        tap("goal", goal)
        sleep(1)
        mark("typeStart")
        for ch in "Finish chem problem set 3" {
            goal.typeText(String(ch))
        }
        mark("typeEnd")
        sleep(1)

        // 3. Start the run
        if !start.isHittable || start.frame.maxY > app.frame.maxY - 360 {
            drag("toStart", x: 215, from: 300, to: 120)
            sleep(1)
        }
        tap("start", start)
        mark("runStarted")
        sleep(10)

        // A quick break: Pause, then Resume.
        tap("pause", app.buttons["Pause"])
        sleep(2)
        tap("resume", app.buttons["Resume"])

        // 4. The run finishes on its own at 60x (30 min of focus in 30 s).
        let complete = app.staticTexts["Run complete!"]
        XCTAssertTrue(complete.waitForExistence(timeout: 90))
        mark("summary")
        sleep(3)

        // 5. Reflect on the goal, then pick a card and share it.
        let doneOutcome = app.buttons.matching(NSPredicate(format: "label == 'Done'")).allElementsBoundByIndex
            .max(by: { $0.frame.midY < $1.frame.midY })!
        tap("outcomeDone", doneOutcome)
        sleep(2)
        drag("summary", x: 215, from: 760, to: 300)
        sleep(2)
        tap("styleMap", app.buttons["Map"])
        sleep(2)
        tap("styleRoute", app.buttons["Route"])
        sleep(2)
        tap("share", app.buttons["Share PNG"])
        sleep(4)
        mark("end")
    }
}
