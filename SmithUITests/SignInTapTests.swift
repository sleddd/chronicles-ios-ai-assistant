import XCTest

/// Taps Sign in the way a person does, to reproduce the iPad crash on that tap
/// (`-[UIGestureRecognizer _delayTouchesForEvent:inPhase:]`, "object cannot be nil", 19 Dec 2026).
/// The server is an address that can't exist (`.invalid` never resolves), so no request reaches
/// any real server and no account is used: the crash happened whether or not sign-in went through.
@MainActor
final class SignInTapTests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
    }

    func testTappingSignInDoesNotCrash() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ChroniclesServerURL", "https://smith-ui-test.invalid"]
        app.launch()

        let page = app.webViews.firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 30), "the web view never appeared")
        let email = page.textFields["Email address"].firstMatch
        XCTAssertTrue(email.waitForExistence(timeout: 30), "the sign-in page never appeared")
        email.tap()
        email.typeText("someone@example.com")
        let password = page.secureTextFields["Password"].firstMatch
        password.tap()
        password.typeText("not-a-real-password")

        page.buttons["Sign in"].firstMatch.tap()

        // Still running a few seconds later, and still answering touches
        sleep(4)
        XCTAssertEqual(app.state, .runningForeground, "Smith stopped after Sign in was tapped")
        page.tap()
        sleep(2)
        XCTAssertEqual(app.state, .runningForeground, "Smith stopped on the next tap")
    }
}
