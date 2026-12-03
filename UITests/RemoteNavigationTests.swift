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
        XCTAssertTrue(app.staticTexts["Spot volatility"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["SPY session chart"].exists)
        capture(app, "benchmarks-1080")
        remote.press(.down)
        remote.press(.select)
        XCTAssertTrue(app.buttons["Back to overview"].waitForExistence(timeout: 5))
        capture(app, "benchmark-detail-1080")
        remote.press(.menu)
        XCTAssertTrue(app.staticTexts["Spot volatility"].waitForExistence(timeout: 5))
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
        XCTAssertTrue(app.staticTexts["Spot volatility"].waitForExistence(timeout: 5))
    }

    func testHeldDashboardCanResumeFromTheRemote() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-marketServerURL", "", "-sectorRotationSeconds", "6"]
        app.launch()
        let remote = XCUIRemote.shared
        let hold = app.buttons["Hold view · 6s"]
        let resume = app.buttons["Resume rotation"]
        XCTAssertTrue(app.staticTexts["Spot volatility"].waitForExistence(timeout: 8))
        for _ in 0..<4 where !hold.hasFocus { remote.press(.down) }
        if hold.hasFocus { remote.press(.select) }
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
            // Move across the navigation row above the video, then into its header.
            for _ in 0..<3 { remote.press(.right) }
            remote.press(.down)
            XCTAssertTrue(button.hasFocus)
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
        XCTAssertTrue(app.staticTexts["Spot volatility"].waitForExistence(timeout: 8))
    }
}
