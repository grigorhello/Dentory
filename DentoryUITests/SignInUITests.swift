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

        signInWithoutAClinic(app)
        XCTAssertFalse(app.staticTexts["You no longer have access to this clinic."].exists, "Signed out as revoked")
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

    /// The clinic step offers Sign out and Delete account, so an account without a clinic can leave without making
    /// one (decisions log, 2026-12-28). Sign out ends on a clean Sign in, and the same account signs in to the clinic
    /// step again.
    @MainActor
    func testTheClinicStepSignsOutToSignIn() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-signedOut"]
        app.launch()

        signInWithoutAClinic(app)
        XCTAssertTrue(app.buttons["onboard.deleteAccount"].exists, "No Delete account on the clinic step")
        XCTAssertFalse(app.buttons["onboard.back"].exists, "Back on the clinic step")
        let signOut = app.buttons["onboard.signOut"]
        XCTAssertTrue(signOut.exists, "No Sign out on the clinic step")
        scrollIntoView(signOut, in: app)
        tapWhenReady(signOut)

        XCTAssertTrue(app.buttons["signin.submit"].waitForExistence(timeout: 5), "Sign in did not show")
        XCTAssertTrue(app.staticTexts["Create your clinic"].waitForNonExistence(timeout: 2), "The clinic step stayed")
        XCTAssertFalse(app.buttons["onboard.signOut"].exists, "A sign-up step was left under Sign in")
        XCTAssertFalse(app.buttons["onboard.back"].exists, "A sign-up step was left pushed")

        signInWithoutAClinic(app)
    }

    /// Delete account on the clinic step opens Account's sheet: an account without a clinic loses only itself; Keep
    /// stays on the step, and the password deletes it and ends on Sign in with the toast, as from Account (MS-164).
    @MainActor
    func testTheClinicStepDeletesTheAccount() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-signedOut"]
        app.launch()

        signInWithoutAClinic(app)
        let deleteAccount = app.buttons["onboard.deleteAccount"]
        scrollIntoView(deleteAccount, in: app)
        tapWhenReady(deleteAccount)
        let message = app.staticTexts["deleteAccount.message"]
        XCTAssertTrue(message.waitForExistence(timeout: 5), "No Delete account sheet")
        XCTAssertEqual(message.label, "Your login, name and email are deleted. This can't be undone.")
        tapWhenReady(app.buttons["deleteAccount.cancel"])
        XCTAssertTrue(message.waitForNonExistence(timeout: 5), "Keep did not close it")
        XCTAssertTrue(app.staticTexts["Create your clinic"].exists, "Keep left the clinic step")

        tapWhenReady(deleteAccount)
        let password = app.secureTextFields["deleteAccount.password"].firstMatch
        XCTAssertTrue(password.waitForExistence(timeout: 5), "No password field")
        tapWhenReady(password)
        app.typeText("smiledental")
        tapWhenReady(app.buttons["deleteAccount.confirm"])
        let toast = app.descendants(matching: .any)["toast"]
        XCTAssertTrue(toast.waitForExistence(timeout: 5), "No toast after the deletion")
        XCTAssertTrue(toast.staticTexts["Account deleted"].exists)
        app.declineSavingPassword()
        XCTAssertTrue(app.buttons["signin.submit"].waitForExistence(timeout: 5), "Sign in did not show")
        XCTAssertFalse(app.staticTexts["Create your clinic"].exists, "The clinic step stayed")
    }

    /// Signs in as `lena@newclinic.ca`, the demo account that never made its clinic, and waits for the clinic step.
    @MainActor
    private func signInWithoutAClinic(_ app: XCUIApplication) {
        let email = app.textFields["signin.email"].firstMatch
        XCTAssertTrue(email.waitForExistence(timeout: 5), "Sign in did not appear")
        email.tap()
        app.typeText("lena@newclinic.ca")
        app.secureTextFields["signin.password"].firstMatch.tap()
        app.typeText("smiledental")
        app.buttons["signin.submit"].tap()
        app.declineSavingPassword()

        XCTAssertTrue(app.staticTexts["Create your clinic"].waitForExistence(timeout: 8), "No clinic step")
        XCTAssertFalse(app.buttons["signin.submit"].exists, "Sign in stayed under the clinic step")
    }

    /// Sign out and Delete account end step 2's scroll content, under City and Country: with the keyboard down they show
    /// on an iPhone 16, and on a shorter screen or at a larger text size the step scrolls up to them.
    @MainActor
    private func scrollIntoView(_ element: XCUIElement, in app: XCUIApplication) {
        var swipes = 0
        while !element.isHittable && swipes < 3 {
            app.scrollViews.firstMatch.swipeUp()
            swipes += 1
        }
    }

    /// Taps once the element is on screen and can take the tap: a sheet still sliding in drops it.
    @MainActor
    private func tapWhenReady(_ element: XCUIElement) {
        let ready = NSPredicate(format: "exists == true AND hittable == true")
        wait(for: [expectation(for: ready, evaluatedWith: element)], timeout: 5)
        element.tap()
    }
}
