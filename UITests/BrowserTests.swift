import XCTest

final class BrowserTests: XCTestCase {
    private let app = XCUIApplication()
    private let policyURL = "https://gtappinfo.top/a-vdm-30/privacy-policy/"

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        app.terminate()
    }

    private func launchWithEntry(_ address: String) throws {
        let data = try JSONEncoder().encode(["address": address, "token": "test"])
        let encoded = data.map { String(format: "%02x", $0) }.joined()
        app.launchArguments = ["-savedEntry", "<" + encoded + ">"]
        app.launch()
    }

    private func waitForOrientation(_ orientation: UIDeviceOrientation, browser: XCUIElement? = nil) {
        XCUIDevice.shared.orientation = orientation
        let screen = app.windows.firstMatch
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let frame = screen.frame
            guard !frame.isEmpty, (frame.width > frame.height) == orientation.isLandscape else { return false }
            return browser == nil || browser?.frame == frame
        }, object: nil)
        wait(for: [ready], timeout: 10)
    }

    func testPolicyStaysVisibleAndClosesToPortraitGame() {
        app.launchArguments = ["-simulate-entry-timeout"]
        app.launch()
        let policy = app.buttons["privacyPolicy"]
        XCTAssertTrue(policy.waitForExistence(timeout: 10))
        XCTAssertTrue(policy.isHittable)
        XCTAssertEqual(policy.label, "Privacy Policy")
        XCTAssertGreaterThanOrEqual(policy.frame.height, 44)
        XCTAssertTrue(app.buttons["Enter the Factory"].isHittable)
        let initialPosition = policy.frame
        app.swipeUp()
        XCTAssertEqual(policy.frame, initialPosition)
        policy.tap()
        let web = app.webViews[policyURL]
        XCTAssertTrue(web.waitForExistence(timeout: 10))
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft, .landscapeRight] {
            waitForOrientation(orientation, browser: web)
            XCTAssertTrue(app.buttons["closePolicy"].isHittable)
        }
        app.buttons["closePolicy"].tap()
        XCTAssertTrue(policy.waitForExistence(timeout: 10))
        let screen = app.windows.firstMatch
        let portrait = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            screen.frame.height > screen.frame.width
        }, object: nil)
        wait(for: [portrait], timeout: 8)
        app.buttons["Enter the Factory"].tap()
        XCTAssertTrue(app.staticTexts["Six shifts. One perfect flow."].waitForExistence(timeout: 6))
        XCTAssertFalse(policy.exists)
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "First Shift")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Run"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["Run"].isHittable)
    }

    func testSavedEntryOpensWithoutCloseButton() throws {
        try launchWithEntry(policyURL)
        let web = app.webViews[policyURL]
        XCTAssertTrue(web.waitForExistence(timeout: 10))
        waitForOrientation(.landscapeRight, browser: web)
        XCTAssertFalse(app.buttons["closePolicy"].exists)
        XCTAssertFalse(app.buttons["privacyPolicy"].exists)
    }

    func testFailedEntryCanRetryOrOpenGame() throws {
        try launchWithEntry("https://127.0.0.1:1/")
        let retry = app.buttons["Retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 12))
        retry.tap()
        let game = app.buttons["Open game"]
        XCTAssertTrue(game.waitForExistence(timeout: 12))
        game.tap()
        XCTAssertTrue(app.buttons["privacyPolicy"].waitForExistence(timeout: 8))
    }
}
