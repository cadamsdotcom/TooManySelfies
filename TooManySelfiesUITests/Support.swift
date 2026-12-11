import XCTest

extension XCUIApplication {
    /// The app as a fresh install finds it: nothing saved, and photo access not yet asked for.
    static func freshInstall() -> XCUIApplication {
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .photos)
        app.launchArguments += ["-resetState"]
        return app
    }
}

extension XCUIApplication {
    /// Home's ☰ menu, then Settings…, scrolled to the app icon's switches at the foot of the form.
    func openSettings() -> SettingsSheet {
        buttons["Menu"].tapWhenReady()
        buttons["Settings…"].tapWhenReady()
        let sheet = SettingsSheet(app: self)
        XCTAssertTrue(navigationBars["Settings"].waitForExistence(timeout: 10), "Settings didn't open")
        for _ in 0..<6 where !sheet.includeDeleteList.isHittable { collectionViews.firstMatch.swipeUp() }
        XCTAssertTrue(sheet.includeDeleteList.isHittable, "The app icon settings aren't on screen")
        return sheet
    }
}

struct SettingsSheet {
    let app: XCUIApplication
    var badge: XCUIElement { app.switches["Show count on app icon"] }
    var includeDeleteList: XCUIElement { app.switches["Include items ready to delete"] }
}

extension XCUIElement {
    /// A switch in a form: tapping the row's middle lands on its label, which doesn't flip it.
    func flip() {
        let control = switches.firstMatch
        (control.exists ? control : self).tap()
    }

    func waitForValue(_ value: String, timeout: TimeInterval = 10) -> Bool {
        let matches = NSPredicate(format: "value == %@", value)
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: matches, object: self)], timeout: timeout) == .completed
    }

    func tapWhenReady(timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(waitForExistence(timeout: timeout), "\(self) didn't appear", file: file, line: line)
        tap()
    }
}

/// iOS's own prompts belong to the home screen, not to the app.
enum Springboard {
    static let app = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    /// iOS asks once per install, so on a later run there's nothing to tap.
    static func allowNotifications() {
        tap("Allow", timeout: 4)
    }

    static func allowPhotoAccess() {
        tap("Allow Full Access")
    }

    /// Taps a button on a system prompt, if the prompt appears: iOS asks only once.
    @discardableResult
    static func tap(_ button: String, timeout: TimeInterval = 10) -> Bool {
        let target = app.buttons[button]
        guard target.waitForExistence(timeout: timeout) else { return false }
        target.tap()
        return true
    }
}
