import XCTest

/// Walks the app from a fresh install, system prompts included.
final class OnboardingTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// The introduction, photo access, the first read of the library, then Home.
    func testFirstLaunchReachesHome() {
        let app = XCUIApplication.freshInstall()
        app.launch()

        app.buttons["Proceed"].tapWhenReady()
        Springboard.allowPhotoAccess()

        XCTAssertTrue(app.staticTexts["Similar photos"].waitForExistence(timeout: 60), "Home didn't appear")
        XCTAssertTrue(app.staticTexts["Large items"].exists)
    }
}
