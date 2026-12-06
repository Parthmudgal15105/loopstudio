import XCTest

final class LayerTests: StudioUITest {
    func testLayerLoopPersistsAndDoesNotChangeSketchLoop() {
        launch(seed: "demo")
        openSketch()
        XCTAssertEqual(element("lane.0.loop").value as? String, "Off")
        tap("lane.0.loop")
        XCTAssertEqual(element("lane.0.loop").value as? String, "On")
        XCTAssertEqual(element("transport.loop").value as? String, "Off")
        tap("lane.0")
        XCTAssertEqual(element("layer.loop").value as? String, "1")
        tap("layer.loop")
        XCTAssertEqual(element("layer.loop").value as? String, "0")
        tap("layer.loop")
        app.buttons["Done"].tap()
        app.terminate(); app.launchArguments.append("-uiTestingKeepLibrary"); app.launch()
        openSketch()
        XCTAssertEqual(element("lane.0.loop").value as? String, "On")
        XCTAssertEqual(element("lane.1.loop").value as? String, "Off")
        tap("transport.loop")
        XCTAssertEqual(element("transport.loop").value as? String, "On")
        tap("transport.play")
        XCTAssertTrue(element("transport.play").label.contains("Stop"))
        tap("transport.play")
    }
    func testEditRemoveAndUndo() {
        launch(seed: "demo")
        openSketch()
        tap("lane.0")
        let name = element("layer.name")
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.press(forDuration: 1.1)
        let selectAll = app.menuItems["Select All"]
        if selectAll.exists { selectAll.tap() }
        name.typeText("Voice renamed\n")
        let slider = reveal("layer.volume")
        let before = slider.value as? String
        slider.adjust(toNormalizedSliderPosition: 0.4)
        XCTAssertNotEqual(slider.value as? String, before, "Volume did not change")
        tap("layer.mute")
        XCTAssertEqual(element("layer.mute").value as? String, "On")
        tap("layer.solo")
        XCTAssertEqual(element("layer.solo").value as? String, "On")
        shot("controls")
        app.buttons["Done"].tap()
        XCTAssertTrue(element("lane.0").label.contains("Voice renamed"))
        tap("lane.0")
        XCTAssertEqual(element("layer.name").value as? String, "Voice renamed")
        tap("layer.remove")
        // The confirmation's button has the same label as the row that opened it; tap the confirmation.
        let confirm = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", "Remove Layer", "layer.remove")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        let removed = NSPredicate(format: "NOT (label CONTAINS %@)", "Voice renamed")
        expectation(for: removed, evaluatedWith: element("lane.0"))
        waitForExpectations(timeout: 5)
        tap("undo.button")
        XCTAssertTrue(element("lane.0").label.contains("Voice renamed"))
        shot("undo")
        assertNoUnexpectedPresentation()
    }
}
