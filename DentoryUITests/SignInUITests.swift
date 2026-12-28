import XCTest

final class SignInUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testSigningInAsTheDemoAdminLandsOnHome() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-signedOut"]
        app.launch()

        let email = app.textFields["signin.email"].firstMatch
        XCTAssertTrue(email.waitForExistence(timeout: 5), "Sign in did not appear")
        let submit = app.buttons["signin.submit"]
        XCTAssertFalse(submit.isEnabled, "Sign in is enabled before the fields are filled")

        // The component carries the id, so focus is checked on the app, not the element.
        email.tap()
        app.typeText("sarah@smiledental.ca")
        let password = app.secureTextFields["signin.password"].firstMatch
        password.tap()
        app.typeText("wrong")
        XCTAssertTrue(submit.isEnabled)
        submit.tap()
        XCTAssertTrue(app.staticTexts["Wrong password."].waitForExistence(timeout: 5), "No inline password error")

        password.tap()
        app.typeText("smiledental")
        XCTAssertTrue(app.staticTexts["Wrong password."].waitForNonExistence(timeout: 2), "Typing did not clear it")
        submit.tap()
        XCTAssertTrue(app.staticTexts["Smile Dental"].waitForExistence(timeout: 8), "Home did not appear")
    }

    /// An account that never made its clinic (sign-up's first step, then the app closed) signs in to admin sign-up's
    /// clinic step, not to "You no longer have access to this clinic."; the clinic it makes carries the account's name
    /// (fix of MS-111, #82).
    @MainActor
    func testSigningInWithoutAClinicOpensTheClinicStep() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-signedOut"]
        app.launch()

        let email = app.textFields["signin.email"].firstMatch
        XCTAssertTrue(email.waitForExistence(timeout: 5), "Sign in did not appear")
        email.tap()
        app.typeText("lena@newclinic.ca")
        app.secureTextFields["signin.password"].firstMatch.tap()
        app.typeText("smiledental")
        app.buttons["signin.submit"].tap()
        app.declineSavingPassword()

        XCTAssertTrue(app.staticTexts["Create your clinic"].waitForExistence(timeout: 8), "No clinic step")
        XCTAssertFalse(app.staticTexts["You no longer have access to this clinic."].exists, "Signed out as revoked")
        XCTAssertFalse(app.buttons["signin.submit"].exists, "Sign in stayed under the clinic step")
        app.textFields["onboard.clinicName"].firstMatch.tap()
        app.typeText("Park Dental")
        app.textFields["onboard.city"].firstMatch.tap()
        app.typeText("Toronto")
        app.buttons["onboard.continue"].tap()

        let skip = app.buttons["onboard.skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5), "Step 3 did not appear")
        skip.tap()
        XCTAssertTrue(app.staticTexts["Park Dental"].waitForExistence(timeout: 8), "Home did not appear")

        app.buttons["home.header.account"].tap()
        let user = app.descendants(matching: .any)["more.user"]
        XCTAssertTrue(user.waitForExistence(timeout: 5), "Account did not open")
        XCTAssertTrue(user.label.contains("Dr. Lena Park"), "The card reads \(user.label)")
    }
}
