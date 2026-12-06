import XCTest

/// Export a sketch to Files, then add the exported stem back from Files and play it. Uses the system document picker.
final class FilesTests: StudioUITest {
    func testExportImportRoundTrip() {
        launch()
        tap("library.recordNewIdea")
        tap("source.voice")
        tap("transport.record")
        XCTAssertTrue(element("lane.0").waitForExistence(timeout: 10))
        let title = element("sketch.title").label

        // Export: the picker opens in move mode; save into On My iPhone/iPad.
        menuItem("sketch.export")
        openLocalStorage()
        // iOS 27 identifies the action button; iOS 26 only labels it.
        let move = app.buttons.matching(NSPredicate(format: "identifier == 'DOCPicker.actionButton' OR label IN {'Save', 'Move'}")).firstMatch
        XCTAssertTrue(move.waitForExistence(timeout: 10), "No Move button\n\(app.debugDescription)")
        shot("export-picker")
        move.tap()
        // Export folders carry the time, so an earlier export never collides with this one.
        let confirmed = app.staticTexts["Exported to Files"].waitForExistence(timeout: 10)
        shot("after-export")

        // Import the exported voice stem back into the sketch.
        menuItem("sketch.import")
        openLocalStorage()
        let folder = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 10), "No exported folder \(title)\n\(app.debugDescription)")
        folder.tap()
        let stem = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", "01 Voice")).firstMatch
        XCTAssertTrue(stem.waitForExistence(timeout: 10), "No exported stem\n\(app.debugDescription)")
        expectation(for: NSPredicate(format: "hittable == true"), evaluatedWith: stem)
        waitForExpectations(timeout: 5)
        shot("import-picker")
        stem.tap()
        let open = app.buttons["Open"]
        if open.waitForExistence(timeout: 2) {
            let enabled = NSPredicate(format: "exists == true AND enabled == true")
            // The iPad icon grid can ignore the first tap while it settles.
            let selected = XCTNSPredicateExpectation(predicate: enabled, object: open)
            if XCTWaiter.wait(for: [selected], timeout: 3) != .completed {
                expectation(for: NSPredicate(format: "hittable == true"), evaluatedWith: stem)
                waitForExpectations(timeout: 5)
                stem.tap()
            }
            expectation(for: enabled, evaluatedWith: open)
            waitForExpectations(timeout: 5)
            open.tap()
        }
        XCTAssertTrue(element("lane.1").waitForExistence(timeout: 10), "Imported layer missing")
        XCTAssertTrue(confirmed, "No export confirmation")
        XCTAssertTrue(element("lane.1").label.contains("01 Voice"), element("lane.1").label)
        shot("imported")
        tap("transport.play")
        expectation(for: NSPredicate(format: "label CONTAINS %@", "Stop"), evaluatedWith: element("transport.play"))
        waitForExpectations(timeout: 10)
        tap("transport.play")
    }

    /// Opens the sketch menu and taps an item once the menu has finished opening (it can take seconds on a loaded simulator).
    private func menuItem(_ id: String) {
        tap("sketch.menu")
        let item = element(id)
        XCTAssertTrue(item.waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 1.5)
        for _ in 0..<3 {
            item.tap()
            Thread.sleep(forTimeInterval: 1)
            if !item.exists { return }
        }
        XCTFail("Menu item \(id) did not respond")
    }

    /// Goes to On My iPhone (or iPad) in the document picker, unless it is already there.
    private func openLocalStorage() {
        let local = NSPredicate(format: "identifier BEGINSWITH 'DOC.browsingRoot' AND identifier CONTAINS 'LocalStorage'")
        let picker = app.otherElements["Browse View (Picker)"]
        XCTAssertTrue(picker.waitForExistence(timeout: 40), "No document picker\n\(app.debugDescription)")
        if app.otherElements.matching(local).firstMatch.waitForExistence(timeout: 3) { return }
        // Back out to Browse, then pick the local location.
        for _ in 0..<3 where !app.cells.matching(NSPredicate(format: "label BEGINSWITH 'On My'")).firstMatch.exists {
            let back = app.buttons.matching(NSPredicate(format: "identifier == 'BackButton' OR label == 'Browse'")).allElementsBoundByIndex.last
            guard let back, back.exists else { break }
            back.tap()
        }
        let cell = app.cells.matching(NSPredicate(format: "label BEGINSWITH 'On My'")).firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 5), "No On My iPhone location\n\(app.debugDescription)")
        cell.tap()
        XCTAssertTrue(app.otherElements.matching(local).firstMatch.waitForExistence(timeout: 5), "Did not open On My iPhone")
    }
}
