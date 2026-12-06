import XCTest

class StudioUITest: XCTestCase {
    var app: XCUIApplication!
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        addUIInterruptionMonitor(withDescription: "Unexpected system alert") { alert in
            XCTFail("Unexpected system alert: \(alert.debugDescription)")
            return false
        }
    }
    func launch(seed: String = "empty", calibration: String? = nil, appearance: XCUIDevice.Appearance = .light, ax3: Bool = false, defaultAppearance: Bool = false) {
        XCUIDevice.shared.appearance = appearance
        app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-uiTestingSeed", seed, "-uiTestingAppearance", defaultAppearance ? "default" : appearance == .dark ? "dark" : "light"]
        if let calibration { app.launchArguments += ["-uiTestingCalibration", calibration] }
        if ax3 { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"] }
        app.launch()
        XCTAssertTrue(app.buttons["library.recordNewIdea"].waitForExistence(timeout: 15))
        assertNoUnexpectedPresentation()
    }
    func openSketch(_ index: Int = 1) {
        tap("library.sketch.\(index)")
        tap("library.sketch.\(index).open")
    }
    // SwiftUI toolbar menus carry the identifier on both the wrapper and the button, so take the first match.
    func element(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    /// Scrolls the frontmost scrollable content until the element is on screen, as a user would.
    @discardableResult func reveal(_ id: String, timeout: TimeInterval = 8) -> XCUIElement {
        let value = element(id)
        XCTAssertTrue(value.waitForExistence(timeout: timeout), "Missing \(id)")
        let scrollView = app.scrollViews.containing(.any, identifier: id).firstMatch
        var attempts = 0
        // Also scroll content out from under the floating Record new idea bar: a centre tap there would hit the bar.
        func covered() -> Bool {
            let bar = element("library.recordNewIdea")
            return id != "library.recordNewIdea" && bar.isHittable && value.frame.intersects(bar.frame.insetBy(dx: 0, dy: -4))
        }
        // Hittability and centre visibility do not guarantee that a control is
        // clear of an iPad form sheet's clipped bottom edge.
        func outsideScrollView() -> Bool {
            scrollView.exists && !scrollView.frame.contains(value.frame)
        }
        // Small steps, in whichever direction brings the element fully into view, so tall cards are not overshot.
        while (!value.isHittable || covered() || value.frame.minY < 0 || outsideScrollView()) && attempts < 8 {
            // Use the containing viewport, not the dimmed area surrounding a
            // centred iPad sheet. Instrument controls use their own scroll view.
            let viewport = scrollView.exists ? scrollView : app.windows.firstMatch
            let frame = viewport.frame
            let up = value.frame.minY >= frame.minY
            // Layer Settings has a padded side gutter: drag there so scrolling
            // never adjusts its volume slider or toggles a layer control.
            let startX: CGFloat = id.hasPrefix("layer.") && scrollView.exists ? 0.98 : 0.5
            let start = viewport.coordinate(withNormalizedOffset: CGVector(dx: startX, dy: 0.55))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: (up ? -1 : 1) * frame.height * 0.15)))
            attempts += 1
        }
        XCTAssertFalse(outsideScrollView(), "Not fully visible: \(id), \(value.frame)")
        return value
    }
    func tap(_ id: String, timeout: TimeInterval = 8) {
        let value = reveal(id, timeout: timeout)
        XCTAssertTrue(value.isHittable, "Not hittable: \(id), \(value.frame)")
        value.tap()
    }
    func assertNoUnexpectedPresentation(allowing expected: String? = nil) {
        let alerts = app.alerts.allElementsBoundByIndex
        for alert in alerts where alert.exists {
            XCTAssertEqual(alert.label, expected, "Unexpected alert: \(alert.label)")
        }
        let sheets = app.sheets.allElementsBoundByIndex
        for sheet in sheets where sheet.exists {
            if let expected { XCTAssertTrue(sheet.label.contains(expected) || sheet.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", expected)).firstMatch.exists, "Unexpected sheet: \(sheet.debugDescription)") }
            else { XCTFail("Unexpected sheet: \(sheet.debugDescription)") }
        }
    }
    func shot(_ step: String) {
        // Include the full-screen UIKit instrument after scene rotation, rather
        // than cropping evidence to the application's previous portrait bounds.
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = "\(name)-\(step)-\(XCUIDevice.shared.appearance == .dark ? "dark" : "light")"
        image.lifetime = .keepAlways
        add(image)
    }
}
