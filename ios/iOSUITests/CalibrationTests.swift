import XCTest

final class CalibrationTests: StudioUITest {
    func testFailureAndClose() {
        launch(seed: "demo", calibration: "fail")
        openSketch()
        tap("sketch.calibrate")
        tap("calibration.start")
        XCTAssertTrue(app.staticTexts["Simulated calibration failed. Try Again."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Try Again"].exists)
        shot("failure")
        tap("calibration.close")
        XCTAssertFalse(element("calibration.start").exists)
        assertNoUnexpectedPresentation()
    }
}
