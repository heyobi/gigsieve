import XCTest

/// Drives the Dynamic Island panel on a simulated iPhone, the way a driver would: other app in front, hold the island.
final class PanelTests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var stop: XCUIElement { springboard.buttons["Stop watching and close this panel"] }

    override func setUp() {
        continueAfterFailure = false
        // The button tests need a quiet panel: an offer arriving would open it by itself.
        app.launchArguments = name.contains("FlexList") ? ["-fakewatch", "-flexlist", "-neutral"] : name.contains("Offer") ? ["-fakewatch", "-neutral"] : ["-fakewatch", "-lateoffer"]
        app.launch()
        XCTAssertTrue(app.buttons["Close the eye"].waitForExistence(timeout: 60), "the session did not start")
        XCUIDevice.shared.press(.home)
        sleep(2)
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func holdIsland(opens: Bool = false) {
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.035)).press(forDuration: 1.2)
        sleep(1)
        // Right after the simulator starts, the first press can be lost.
        if opens, !stop.waitForExistence(timeout: 3) {
            springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.035)).press(forDuration: 1.2)
        }
    }

    func testStopButtonRemovesThePanel() {
        holdIsland(opens: true)
        shot("1-panel-open")
        XCTAssertTrue(stop.waitForExistence(timeout: 5), springboard.debugDescription)
        stop.tap()
        // The CI simulator needs up to ten seconds to start an app's button action.
        XCTAssertTrue(stop.waitForNonExistence(timeout: 25), "the panel stayed")
        shot("2-after-stop")
        XCTAssertFalse(stop.exists)
        holdIsland()
        shot("3-hold-again")
        XCTAssertFalse(stop.exists, "the panel is still there")
        XCTAssertNotEqual(app.state, .runningForeground, "stopping must not open the app")
    }

    /// Waits for a panel button. The panel folds up by itself after some seconds, so it is held open again when needed.
    /// A freshly started CI simulator can show the panel half a minute late and deliver a tap two minutes late.
    private func panelButton(_ label: String, within seconds: TimeInterval) -> XCUIElement? {
        let button = springboard.buttons[label], end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if button.waitForExistence(timeout: 3) { return button }
            if !stop.exists { holdIsland() }
        }
        return nil
    }

    func testEyeAndPlatformButtons() throws {
        try XCTUnwrap(panelButton("Close the eye", within: 90), springboard.debugDescription).tap()
        // Just installed, the simulator may not know the button's action yet ("There is no metadata for SetEyeIntent").
        if panelButton("Open the eye", within: 30) == nil, let again = panelButton("Close the eye", within: 5) { again.tap() }
        XCTAssertNotNil(panelButton("Open the eye", within: 150), springboard.debugDescription)
        shot("1-eye-closed")
        try XCTUnwrap(panelButton("Reading Uber Eats. Switch delivery app", within: 20), springboard.debugDescription).tap()
        XCTAssertNotNil(panelButton("Reading Amazon Flex. Switch delivery app", within: 150), springboard.debugDescription)
        shot("2-flex")
        XCTAssertNotEqual(app.state, .runningForeground)
    }

    func testOfferOpensThePanel() {
        let word = springboard.staticTexts["TAKE"]
        let seen = word.waitForExistence(timeout: 45)
        sleep(2)   // The panel fades its text in.
        shot("1-offer")
        XCTAssertTrue(seen, springboard.debugDescription)
    }

    /// The page itself switches the app to Amazon Flex, and the list shows one mark per block.
    func testFlexListShowsAMarkPerBlock() {
        XCTAssertTrue(springboard.staticTexts["TAKE"].waitForExistence(timeout: 45), springboard.debugDescription)
        sleep(2)
        shot("1-list")
        XCTAssertTrue(springboard.descendants(matching: .any)["1 skip, 2 skip, 3 take"].waitForExistence(timeout: 5), springboard.debugDescription)
        sleep(7)
        shot("2-small-island")
    }

    func testClosingTheAppRemovesThePanel() {
        // Open the app switcher and throw the app away.
        let bottom = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.998))
        let middle = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        bottom.press(forDuration: 0.05, thenDragTo: middle, withVelocity: .slow, thenHoldForDuration: 1)
        sleep(1)
        shot("1-switcher")
        middle.press(forDuration: 0.02, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02)),
                     withVelocity: .fast, thenHoldForDuration: 0)
        sleep(3)
        shot("2-closed")
        XCTAssertEqual(app.state, .notRunning, "the test did not manage to close the app")
        XCUIDevice.shared.press(.home)
        sleep(1)
        holdIsland()
        shot("3-hold-island")
        XCTAssertFalse(stop.exists, "the panel outlived the app")
    }
}
