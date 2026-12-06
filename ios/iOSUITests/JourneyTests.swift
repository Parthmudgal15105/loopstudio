import XCTest

final class JourneyTests: StudioUITest {
    func testPianoFromLibrarySourcePicker() {
        launch()
        tap("library.recordNewIdea")
        XCTAssertTrue(element("source.voice").exists)
        XCTAssertTrue(element("source.guitar").exists)
        tap("source.piano (midi)")
        XCTAssertTrue(element("key.60").waitForExistence(timeout: 15))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: element("instrument.record"))
        waitForExpectations(timeout: 15)
        tap("instrument.record")
        XCTAssertTrue(element("instrument.status").label.contains("Recording"))
        let before = element("instrument.time").label
        expectation(for: NSPredicate(format: "label != %@", before), evaluatedWith: element("instrument.time"))
        waitForExpectations(timeout: 5)
        tap("key.60"); tap("key.64"); tap("key.67")
        shot("piano-recording")
        tap("instrument.record")
        tap("instrument.done")
        XCTAssertTrue(element("lane.0").waitForExistence(timeout: 10))
        XCTAssertTrue(element("lane.0").label.contains("Warm Upright"))
        tap("lane.0")
        XCTAssertTrue(element("layer.midi.noteCount").label.contains("3") || element("layer.midi.noteCount").value as? String == "3")
    }
    func testRecordPlayAndCalibratedOverdub() {
        launch()
        tap("library.recordNewIdea")
        XCTAssertTrue(element("source.voice").waitForExistence(timeout: 5))
        shot("source")
        tap("source.voice")
        XCTAssertTrue(element("transport.record").waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Stop & Keep"].waitForExistence(timeout: 5))
        let before = element("transport.time").label
        let advanced = NSPredicate(format: "label != %@", before)
        expectation(for: advanced, evaluatedWith: element("transport.time"))
        waitForExpectations(timeout: 5)
        shot("recording")
        tap("transport.record")
        XCTAssertTrue(app.staticTexts["Take saved"].waitForExistence(timeout: 5))
        XCTAssertTrue(element("lane.0").waitForExistence(timeout: 5))
        shot("saved")
        // Starting the audio engine takes a moment on a real device; wait for the state rather than reading it at once.
        tap("transport.play")
        expectation(for: NSPredicate(format: "label CONTAINS %@", "Stop"), evaluatedWith: element("transport.play"))
        waitForExpectations(timeout: 5)
        tap("transport.play")
        expectation(for: NSPredicate(format: "label CONTAINS %@", "Play"), evaluatedWith: element("transport.play"))
        waitForExpectations(timeout: 5)
        tap("transport.record")
        tap("source.guitar")
        XCTAssertTrue(element("calibration.start").waitForExistence(timeout: 5))
        shot("calibration")
        tap("calibration.start")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "16.7 ms")).firstMatch.waitForExistence(timeout: 5))
        shot("calibrated")
        tap("calibration.recordNow")
        XCTAssertTrue(app.staticTexts["Stop & Keep"].waitForExistence(timeout: 5))
        sleep(2)
        tap("transport.record")
        XCTAssertTrue(element("lane.1").waitForExistence(timeout: 5))
        XCTAssertTrue(element("lane.0").label.contains("Voice"))
        XCTAssertTrue(element("lane.1").label.contains("Guitar"))
        shot("two-lanes")
        assertNoUnexpectedPresentation()
    }
}

extension JourneyTests {
    func testDiscardKeepsUndo() {
        launch()
        tap("library.recordNewIdea")
        tap("source.voice")
        XCTAssertTrue(element("transport.discard").waitForExistence(timeout: 5))
        sleep(2)
        tap("transport.discard")
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element("lane.0"))
        waitForExpectations(timeout: 5)
        tap("undo.button")
        XCTAssertTrue(element("lane.0").waitForExistence(timeout: 5))
    }
}
