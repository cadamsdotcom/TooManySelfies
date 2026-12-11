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

extension XCUIElement {
    func tapWhenReady(timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(waitForExistence(timeout: timeout), "\(self) didn't appear", file: file, line: line)
        tap()
    }
}

/// iOS's own prompts belong to the home screen, not to the app.
enum Springboard {
    static let app = XCUIApplication(bundleIdentifier: "com.apple.springboard")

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
