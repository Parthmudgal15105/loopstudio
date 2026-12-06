import XCTest

final class LayoutTests: StudioUITest {
    func testLight() { verify(appearance: .light, ax3: false) }
    func testDark() { verify(appearance: .dark, ax3: false) }
    func testAX3Light() { verify(appearance: .light, ax3: true) }
    func testAX3Dark() { verify(appearance: .dark, ax3: true) }
    private func verify(appearance: XCUIDevice.Appearance, ax3: Bool) {
        launch(seed: "demo", appearance: appearance, ax3: ax3)
        // Preserve the 44 pt requirement, allowing only layout rounding noise.
        let minimumTargetSize: CGFloat = 44 - 0.01
        check(["library.newSketch", "library.settings", "library.recordNewIdea", "library.continueCard", "library.sketchRow.1"])
        shot(ax3 ? "library-ax3" : "library")
        openSketch()
        check(["sketch.title", "sketch.menu", "sketch.calibrate", "lane.0", "lane.1", "transport.play", "transport.record", "transport.loop", "transport.time", "transport.source"])
        let buttons = ["transport.play", "transport.record", "transport.loop"].map(element)
        for i in 0..<buttons.count { for j in (i + 1)..<buttons.count {
            XCTAssertTrue(buttons[i].frame.intersection(buttons[j].frame).isEmpty, "Transport overlap: \(buttons[i].identifier) \(buttons[i].frame) and \(buttons[j].identifier) \(buttons[j].frame)")
        } }
        for (index, expected) in ["Voice", "Guitar"].enumerated() {
            let lane = element("lane.\(index)")
            XCTAssertTrue(lane.label.contains(expected), "Lane \(index) truncated or wrong: \(lane.label), frame \(lane.frame)")
        }
        shot(ax3 ? "sketch-ax3" : "sketch")
        for id in ["lane.0.mute", "lane.0.solo", "lane.0.loop", "transport.play", "transport.loop", "transport.rewind", "transport.source", "transport.record"] {
            let control = reveal(id)
            XCTAssertGreaterThanOrEqual(control.frame.width, minimumTargetSize)
            XCTAssertGreaterThanOrEqual(control.frame.height, minimumTargetSize)
        }
        tap("transport.record")
        check(["source.voice", "source.guitar", "source.piano (midi)"])
        tap("source.piano (midi)")
        XCTAssertTrue(element("key.60").waitForExistence(timeout: 15))
        check(["instrument.done", "instrument.sound", "instrument.record", "instrument.octaveDown", "instrument.octaveUp", "instrument.sustain"])
        let whiteKey = element("key.60")
        XCTAssertGreaterThanOrEqual(whiteKey.frame.width, minimumTargetSize)
        XCTAssertGreaterThanOrEqual(whiteKey.frame.height, minimumTargetSize)
        for id in ["instrument.done", "instrument.record", "instrument.octaveDown", "instrument.octaveUp", "instrument.sustain"] {
            let control = reveal(id)
            XCTAssertGreaterThanOrEqual(control.frame.width, minimumTargetSize)
            XCTAssertGreaterThanOrEqual(control.frame.height, minimumTargetSize)
        }
        shot(ax3 ? "instrument-ax3" : "instrument")
        tap("instrument.done")
    }
    private func check(_ ids: [String]) {
        let window = app.windows.firstMatch.frame
        let safe = window.insetBy(dx: 0, dy: 0)
        for id in ids {
            let e = reveal(id, timeout: 5)
            XCTAssertTrue(e.isHittable, "\(id) is not hittable; frame \(e.frame), window \(window)")
            let f = e.frame
            XCTAssertTrue(safe.contains(f), "\(id) frame \(f) outside window \(window)")
            // Status bar height differs by device (20 pt on iPhone SE, 24 on iPad, ~54 with a Dynamic Island).
            let statusBar = app.statusBars.firstMatch.exists ? app.statusBars.firstMatch.frame.maxY : (window.width > window.height ? 0 : 20)
            XCTAssertGreaterThanOrEqual(f.minY, window.minY + statusBar - 0.5, "\(id) overlaps status bar (\(statusBar)): \(f)")
            // Scrolling content may pass under bars; fixed controls must stay clear of the home indicator.
            if !id.hasPrefix("library.sketchRow") && !id.hasPrefix("lane.") {
                // Home-button iPhones (20 pt status bar, e.g. iPhone SE) have no home indicator to avoid.
                let homeIndicator: CGFloat = statusBar <= 20 ? 0 : 20
                XCTAssertLessThanOrEqual(f.maxY, window.maxY - homeIndicator + 0.5, "\(id) overlaps home indicator: \(f)")
            }
        }
    }
}
