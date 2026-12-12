import XCTest

final class ReceiverUITests: XCTestCase {
    func testStopModeAndDisconnectAreSeparateActions() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingSeccondScreen"]
        app.launch()
        let stop = app.buttons["receiverStopModeButton"]
        XCTAssertTrue(stop.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["receiverDisconnectButton"].exists)
        stop.tap()
        XCTAssertTrue(app.staticTexts["Paired"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["receiverDisconnectButton"].exists)
    }

    func testIntroCompletesAndBrowseIsAvailable() {
        let app = XCUIApplication()
        app.launch()
        let retry = app.buttons["Search Again"]
        XCTAssertTrue(retry.waitForExistence(timeout: 8))
        XCTAssertTrue(retry.isHittable, "The intro should no longer cover the browse action")
        XCTAssertTrue(app.staticTexts["MACS ON YOUR NETWORK"].exists)
    }

    func testLoadingAndFriendlyErrorStates() {
        let loading = XCUIApplication()
        loading.launchArguments = ["-uiTestingLoading"]
        loading.launch()
        XCTAssertTrue(loading.staticTexts["Connecting"].waitForExistence(timeout: 8))
        let disconnect = loading.buttons["receiverDisconnectButton"]
        XCTAssertTrue(disconnect.exists)
        disconnect.tap()
        XCTAssertTrue(loading.staticTexts["Disconnected"].waitForExistence(timeout: 5))
        loading.terminate()

        let error = XCUIApplication()
        error.launchArguments = ["-uiTestingError"]
        error.launch()
        XCTAssertTrue(error.staticTexts["Could not find a Mac"].waitForExistence(timeout: 8))
        XCTAssertFalse(error.staticTexts["preview error"].exists)
        XCTAssertTrue(error.buttons["Search Again"].exists)
    }

    func testPairingFormRequiresSixDigits() {
        let app = XCUIApplication()
        app.launch()
        let mac = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Choose a Mac:'")).firstMatch
        XCTAssertTrue(mac.waitForExistence(timeout: 45), "Bonjour did not discover the SecVisual Mac")
        mac.tap()
        let field = app.textFields["pairingCodeField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let pair = app.buttons["Pair"]
        XCTAssertFalse(pair.isEnabled)
        field.tap()
        field.typeText("123")
        XCTAssertFalse(pair.isEnabled)
        field.typeText("456")
        XCTAssertTrue(pair.isEnabled)
        XCTAssertTrue(app.buttons["Search Again"].exists)
    }
}
