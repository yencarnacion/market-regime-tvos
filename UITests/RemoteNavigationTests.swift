import XCTest

final class RemoteNavigationTests: XCTestCase {
    private func capture(_ app: XCUIApplication, _ title: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = title
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testRemoteCanOpenBenchmarksSectorsMarketsAndServer() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-marketServerURL", "", "-holdDashboard", "NO", "-sectorRotationSeconds", "45"]
        app.launch()
        let remote = XCUIRemote.shared
        XCTAssertTrue(app.staticTexts["Equity benchmarks"].waitForExistence(timeout: 8))
        let breadth = app.staticTexts["Market breadth"]
        let vix = app.staticTexts["Spot volatility"]
        XCTAssertTrue(breadth.exists && vix.exists)
        XCTAssertLessThan(breadth.frame.midX, vix.frame.minX)
        XCTAssertLessThan(breadth.frame.minY, app.staticTexts["Equity benchmarks"].frame.minY)
        XCTAssertTrue(app.descendants(matching: .any)["Advancing session chart"].exists)
        XCTAssertTrue(app.buttons["SPY session chart"].exists)
        capture(app, "benchmarks-1080")
        remote.press(.down)
        remote.press(.select)
        XCTAssertTrue(app.buttons["Back to overview"].waitForExistence(timeout: 5))
        capture(app, "benchmark-detail-1080")
        remote.press(.menu)
        XCTAssertTrue(app.staticTexts["Equity benchmarks"].waitForExistence(timeout: 5))
        remote.press(.right)
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["Sector performance"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["XLK"].exists)
        XCTAssertTrue(app.staticTexts["XLE"].exists)
        capture(app, "sectors-1080")
        remote.press(.right)
        remote.press(.select)
        XCTAssertTrue(app.buttons["Indices"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["ONEQ"].exists)
        XCTAssertTrue(app.buttons["Next"].exists)
        remote.press(.right)
        remote.press(.select)
        XCTAssertTrue(app.textFields["Server address"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Connect"].exists)
        XCTAssertTrue(app.buttons["15s"].exists)
        XCTAssertTrue(app.buttons["60s"].exists)
        remote.press(.right)
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["Regular session"].waitForExistence(timeout:5))
        XCTAssertTrue(app.staticTexts["Bullish"].exists)
        XCTAssertTrue(app.staticTexts["Favorable"].exists)
        capture(app,"regime-1080")
        remote.press(.menu)
        XCTAssertTrue(app.staticTexts["Equity benchmarks"].waitForExistence(timeout: 5))
    }

    private func focus(_ target: XCUIElement, in app: XCUIApplication) {
        let remote = XCUIRemote.shared
        var lastFrame: CGRect?
        for _ in 0..<16 {
            if target.hasFocus { return }
            let current = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == YES")).firstMatch
            guard current.exists || current.waitForExistence(timeout: 3) else { break }
            let from = current.frame, to = target.frame
            let stalled = lastFrame == from
            lastFrame = from
            if !stalled && abs(from.midY - to.midY) > max(from.height, to.height) / 2 {
                remote.press(to.midY > from.midY ? .down : .up)
            } else {
                remote.press(to.midX > from.midX ? .right : .left)
            }
        }
        XCTAssertTrue(target.hasFocus, "Remote could not reach " + target.label)
    }

    func testFooterArrowsWrapBothWaysWhileHeld() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-marketServerURL", "", "-holdDashboard", "YES"]
        app.launch()
        let previous = app.buttons["previousOverviewCard"], next = app.buttons["nextOverviewCard"]
        XCTAssertTrue(previous.waitForExistence(timeout: 8))
        focus(previous, in: app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["Regular session"].waitForExistence(timeout: 3))
        XCTAssertTrue(previous.hasFocus)
        focus(next, in: app)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["Equity benchmarks"].waitForExistence(timeout: 3))
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["Sector performance"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Resume rotation"].exists)
        capture(app, "manual-overview-paging")
    }

    func testCustomRotationEntryPersists() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-marketServerURL", "", "-holdDashboard", "NO"]
        let remote = XCUIRemote.shared
        app.launch()
        XCTAssertTrue(app.staticTexts["Equity benchmarks"].waitForExistence(timeout: 8))
        focus(app.buttons["Server"], in: app)
        remote.press(.select)
        let field = app.textFields["Custom rotation in seconds"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let preset = app.buttons["90s"]
        focus(preset, in: app)
        remote.press(.select)
        focus(field, in: app)
        remote.press(.select)
        app.typeText("23")
        let done = app.buttons["done"]
        focus(done, in: app)
        remote.press(.select)
        let entered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "23"), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [entered], timeout: 5), .completed)
        let set = app.buttons["Set"]
        XCTAssertTrue(set.isEnabled)
        focus(set, in: app)
        remote.press(.select)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Hold view · 23s"].waitForExistence(timeout: 8))
        focus(app.buttons["Server"], in: app)
        remote.press(.select)
        XCTAssertEqual(field.value as? String, "23")
        capture(app, "custom-rotation-seconds")
        focus(app.buttons["15s"], in: app)
        remote.press(.select)
    }

    func testHeldDashboardCanResumeFromTheRemote() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-marketServerURL", "", "-sectorRotationSeconds", "6"]
        app.launch()
        let remote = XCUIRemote.shared
        let hold = app.buttons["Hold view · 6s"]
        let resume = app.buttons["Resume rotation"]
        XCTAssertTrue(app.staticTexts["Equity benchmarks"].waitForExistence(timeout: 8))
        focus(hold, in: app)
        remote.press(.select)
        XCTAssertTrue(resume.waitForExistence(timeout: 3))
        let rotated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == YES"),
                                                object: app.staticTexts["Sector performance"])
        rotated.isInverted = true
        wait(for: [rotated], timeout: 7)
        XCTAssertTrue(resume.hasFocus)
        remote.press(.select)
        XCTAssertTrue(hold.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Sector performance"].waitForExistence(timeout: 9))
    }

    func testVideoMutePersistsAndCanBeToggledBackFromTheRemote() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-marketServerURL", "", "-holdDashboard", "YES"]
        let remote = XCUIRemote.shared

        func focusVideoMute() -> XCUIElement {
            let button = app.buttons["videoMute"]
            XCTAssertTrue(button.waitForExistence(timeout: 8))
            // Approach the right-hand video panel from the rightmost navigation tab.
            let chart = app.buttons["Chart"]
            for _ in 0..<8 where !chart.hasFocus { remote.press(.right) }
            XCTAssertTrue(chart.hasFocus)
            focus(button, in: app)
            return button
        }

        app.launch()
        let button = focusVideoMute()
        let initial = button.label
        let toggled = initial == "Unmute video" ? "Mute video" : "Unmute video"
        remote.press(.select)
        XCTAssertEqual(button.label, toggled)
        app.terminate()
        app.launch()
        let restored = focusVideoMute()
        XCTAssertEqual(restored.label, toggled)
        remote.press(.select)
        XCTAssertEqual(restored.label, initial)
    }

    func testOverviewRotatesAndReturns() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-marketServerURL", "", "-holdDashboard", "NO", "-sectorRotationSeconds", "3"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Sector performance"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Equity benchmarks"].waitForExistence(timeout: 8))
    }
}
