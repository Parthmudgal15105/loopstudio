import XCTest

final class LibraryTests: StudioUITest {
    func testDisclosureAndInlinePlayback() {
        launch(seed: "demo")
        for index in 0...1 {
            XCTAssertEqual(element("library.sketch.\(index)").value as? String, "Collapsed")
            XCTAssertFalse(element("library.sketch.\(index).play").exists)
            XCTAssertFalse(element("library.sketch.\(index).open").exists)
        }
        tap("library.sketch.0")
        XCTAssertEqual(element("library.sketch.0").value as? String, "Expanded")
        tap("library.sketch.0.play")
        expectation(for: NSPredicate(format: "label CONTAINS %@", "Stop"), evaluatedWith: element("library.sketch.0.play"))
        waitForExpectations(timeout: 5)
        XCTAssertFalse(element("transport.record").exists, "Inline playback navigated away")
        tap("library.sketch.0.play")
        tap("library.sketch.1")
        XCTAssertEqual(element("library.sketch.0").value as? String, "Collapsed")
        XCTAssertFalse(element("library.sketch.0.open").exists)
        XCTAssertTrue(element("library.sketch.1.open").exists)
        tap("library.sketch.1")
        XCTAssertEqual(element("library.sketch.1").value as? String, "Collapsed")
        XCTAssertFalse(element("library.sketch.1.open").exists)
        shot("collapsed")
    }
    func testDefaultDarkAndAppearanceSwitching() {
        launch(defaultAppearance: true)
        tap("library.settings")
        XCTAssertTrue(element("settings.appearance").label.contains("Dark") || element("settings.appearance").value as? String == "Dark")
        shot("default-dark")
        tap("settings.appearance")
        app.buttons["Light"].firstMatch.tap()
        XCTAssertTrue(element("settings.appearance").label.contains("Light") || element("settings.appearance").value as? String == "Light")
        shot("switched-light")
        tap("settings.done")
        app.terminate()
        if let index = app.launchArguments.firstIndex(of: "-uiTestingAppearance") { app.launchArguments.removeSubrange(index...index + 1) }
        app.launch()
        tap("library.settings")
        XCTAssertTrue(element("settings.appearance").label.contains("Light") || element("settings.appearance").value as? String == "Light", "Appearance did not persist")
        tap("settings.appearance")
        app.buttons["Dark"].firstMatch.tap()
        XCTAssertTrue(element("settings.appearance").label.contains("Dark") || element("settings.appearance").value as? String == "Dark")
    }
    func testEmptyLibrary() {
        launch()
        XCTAssertTrue(app.staticTexts["Capture your first idea"].exists)
        XCTAssertTrue(element("library.recordNewIdea").isHittable)
        shot("empty")
    }
    func testDemoLibraryAndSettings() {
        launch(seed: "demo")
        XCTAssertTrue(element("library.continueCard").waitForExistence(timeout: 10))
        XCTAssertTrue(element("library.sketchRow.1").exists)
        shot("demo")
        tap("library.settings")
        XCTAssertTrue(app.navigationBars["Settings & Help"].waitForExistence(timeout: 5))
        XCTAssertEqual(element("settings.output").label.contains("Test Speaker"), true)
        shot("settings")
        tap("settings.done")
        let closed = NSPredicate(format: "exists == false")
        expectation(for: closed, evaluatedWith: app.navigationBars["Settings & Help"])
        waitForExpectations(timeout: 5)
        assertNoUnexpectedPresentation()
    }
}
