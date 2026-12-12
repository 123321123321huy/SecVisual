import XCTest

final class HostUITests: XCTestCase {
    func testPairedDashboardOffersOnlySeccondScreen() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingPaired"]
        app.launch()
        app.activate()
        XCTAssertTrue(app.buttons["modeseccondScreen"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["openSettingsButton"].exists)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mode'")).count, 1)
    }

    func testIntroEndsAndRetryButtonCanBePressed() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingBonjourError"]
        app.launch()
        app.activate()
        XCTAssertTrue(app.staticTexts["Could not connect"].waitForExistence(timeout: 8))
        let retry = app.buttons["retryBonjourButton"]
        XCTAssertTrue(retry.exists)
        retry.click()
    }

    func testSettingsOpensVoluntaryDonationDetails() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestingPaired"]
        app.launch()
        app.activate()
        let settings = app.buttons["openSettingsButton"]
        XCTAssertTrue(settings.waitForExistence(timeout: 8))
        settings.click()
        let openDetails = app.buttons["openDonationDetailsButton"]
        if !openDetails.waitForExistence(timeout: 2) { settings.click() }
        XCTAssertTrue(openDetails.waitForExistence(timeout: 8))
        openDetails.click()
        if !app.staticTexts["Bitcoin (BTC)"].waitForExistence(timeout: 2) { openDetails.click() }
        XCTAssertTrue(app.staticTexts["Bitcoin (BTC)"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Solana (SOL)"].exists)
        XCTAssertTrue(app.staticTexts["Donations are optional. Check the network and address in your own wallet before sending funds."].exists)
    }
}
