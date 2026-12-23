import XCTest

final class BettleUITests: XCTestCase {
    @MainActor
    func testMainScreenTargetPresetsAndTrays() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()

        let targetButton = app.buttons["bettle.targetButton"]
        XCTAssertTrue(targetButton.waitForExistence(timeout: 5))

        // Select 94°C Pour-Over preset to normalize starting target
        let preset94 = app.buttons["bettle.preset.94"]
        XCTAssertTrue(preset94.exists)
        preset94.tap()
        XCTAssertTrue((targetButton.value as? String ?? "").contains("94"))

        // Step down -> 93, step up -> 94
        let stepDown = app.buttons["bettle.stepDown"]
        let stepUp = app.buttons["bettle.stepUp"]
        XCTAssertTrue(stepDown.exists)
        XCTAssertTrue(stepUp.exists)
        stepDown.tap()
        XCTAssertTrue((targetButton.value as? String ?? "").contains("93"))
        stepUp.tap()
        XCTAssertTrue((targetButton.value as? String ?? "").contains("94"))

        // Switch preset to 85°C Oolong and back to 94°C
        app.buttons["bettle.preset.85"].tap()
        XCTAssertTrue((targetButton.value as? String ?? "").contains("85"))
        preset94.tap()
        XCTAssertTrue((targetButton.value as? String ?? "").contains("94"))

        // Primary CTA and secondary controls exist
        XCTAssertTrue(app.buttons["bettle.primaryCTA"].exists)
        let guardBadge = app.buttons["bettle.guardBadge"]
        XCTAssertTrue(guardBadge.exists)

        // Guard badge opens Kettle Protection tray and closes cleanly
        guardBadge.tap()
        let trayTitle = app.staticTexts["bettle.trayTitle"]
        XCTAssertTrue(trayTitle.waitForExistence(timeout: 3))
        XCTAssertEqual(trayTitle.label, "Kettle Protection")
        app.buttons["bettle.trayClose"].tap()

        // Tapping target button opens Dial Target numeric keypad tray
        targetButton.tap()
        XCTAssertTrue(trayTitle.waitForExistence(timeout: 3))
        XCTAssertEqual(trayTitle.label, "Dial Target")
        app.buttons["bettle.trayClose"].tap()
    }
}
