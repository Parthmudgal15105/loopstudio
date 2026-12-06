import XCTest
import UIKit

final class InstrumentTests: StudioUITest {
    static let sounds = ["Warm Upright", "Electric Piano", "Acoustic Guitar", "Clean Guitar", "Warm Bass", "Strings", "Soft Pad"]

    func testOnScreenMIDI() {
        launch()
        tap("library.recordNewIdea")
        tap("source.voice")
        tap("transport.record")
        tap("transport.record")
        tap("source.piano (midi)")
        XCTAssertTrue(element("instrument.sound").waitForExistence(timeout: 15))
        XCTAssertTrue(element("key.60").waitForExistence(timeout: 15))
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCTAssertGreaterThan(app.windows.firstMatch.frame.width, app.windows.firstMatch.frame.height, "Instrument must open in landscape")
        }
        // The octave from middle C is on screen when the keys open, on every device.
        for key in ["key.60", "key.64", "key.67", "key.71"] { XCTAssertTrue(element(key).isHittable, "\(key) off screen: \(element(key).frame)") }
        shot("keys-open")
        // Every included sound loads (no silent fallback) and plays.
        for sound in Self.sounds {
            tap("instrument.sound")
            let item = app.buttons[sound].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), "Missing sound \(sound)")
            item.tap()
            expectation(for: NSPredicate(format: "value == %@", sound), evaluatedWith: element("instrument.sound"))
            waitForExpectations(timeout: 15)
            tap("key.60")
        }
        tap("instrument.sound"); app.buttons["Warm Upright"].firstMatch.tap()
        expectation(for: NSPredicate(format: "value == %@", "Warm Upright"), evaluatedWith: element("instrument.sound"))
        waitForExpectations(timeout: 15)
        // Other octaves are reached with the octave buttons (dragging across the keys plays notes, it does not scroll).
        let oldTop = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'key.'")).allElementsBoundByIndex.compactMap { Int($0.identifier.dropFirst(4)) }.max()!
        tap("instrument.octaveDown")
        XCTAssertTrue(element("key.48").waitForExistence(timeout: 3), "C3 missing after octave down")
        XCTAssertTrue(element("key.48").isHittable, "key.48 off screen: \(element("key.48").frame)")
        tap("key.48")
        XCTAssertFalse(element("key.\(oldTop)").exists, "Stale key from the octave above")
        tap("instrument.octaveUp")
        tap("instrument.octaveUp")
        XCTAssertTrue(element("key.95").waitForExistence(timeout: 3))
        let higherTop = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'key.'")).allElementsBoundByIndex.compactMap { Int($0.identifier.dropFirst(4)) }.max()!
        tap("instrument.octaveDown")
        tap("instrument.octaveDown")
        // Keys from the octave that left the range are gone, not hidden under the current keys.
        XCTAssertFalse(element("key.\(higherTop)").exists, "Stale key from the previous octave")
        tap("instrument.octaveUp")
        // Two fingers moving across keys: every note is released afterwards.
        element("key.62").pinch(withScale: 2.5, velocity: 2)
        XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'key.' AND value == 'Playing'")).count, 0, "A key is still sounding")
        let sustain = element("instrument.sustain")
        let wasSelected = sustain.isSelected, oldValue = sustain.value as? String
        tap("instrument.sustain")
        XCTAssertTrue(sustain.isSelected != wasSelected || sustain.value as? String != oldValue, "Sustain did not toggle")
        tap("instrument.sustain")
        // Record a MIDI layer over the voice layer.
        tap("instrument.record")
        XCTAssertFalse(element("instrument.sound").isEnabled, "Sound can change mid-take")
        tap("key.60")
        tap("key.64")
        tap("key.67")
        tap("instrument.record")
        XCTAssertTrue(element("instrument.sound").isEnabled)
        tap("instrument.done")
        XCTAssertTrue(element("lane.1").waitForExistence(timeout: 10))
        XCTAssertTrue(element("lane.1").label.contains("Warm Upright"))
        if UIDevice.current.userInterfaceIdiom == .phone {
            // The first window can retain the dismissed landscape host's frame.
            // Read fresh app and sketch-control frames on every rotation poll.
            expectation(for: NSPredicate { _, _ in
                let frame = self.app.frame
                let record = self.element("transport.record")
                return frame.width > 0 && frame.height > frame.width
                    && record.exists && record.isHittable && frame.contains(record.frame)
                    && !self.element("instrument.done").exists
            }, evaluatedWith: app)
            waitForExpectations(timeout: 10)
        }
        shot("midi-layer")
        // Both layers play back together.
        tap("transport.play")
        expectation(for: NSPredicate(format: "label CONTAINS %@", "Stop"), evaluatedWith: element("transport.play"))
        waitForExpectations(timeout: 10)
        tap("transport.play")
        tap("lane.1")
        let notes = element("layer.midi.noteCount")
        XCTAssertTrue(notes.waitForExistence(timeout: 5))
        XCTAssertTrue(notes.label.contains("3") || (notes.value as? String) == "3", "Expected 3 notes: \(notes.label) \(String(describing: notes.value))")
    }
}
