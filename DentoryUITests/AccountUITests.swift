import XCTest

/// Account (f29 Admin, f30 Staff) from Home's account button: the user card, the rows each role sees, Team, Export
/// CSV's toast, Sign out, which asks first and ends on Sign in, and Delete account (MS-164), which says what goes, asks
/// for the password and ends on Sign in, or sends the only admin to Team.
final class AccountUITests: XCTestCase {
    private let adminRows = ["more.settings", "more.billing", "more.export"]

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testAdminSeesEveryRowAndSignsOut() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting"]
        app.launch()
        openAccount(in: app)

        let user = app.descendants(matching: .any)["more.user"]
        XCTAssertTrue(user.label.contains("Sarah Mitchell"), "The card reads \(user.label)")
        XCTAssertTrue(user.label.contains("Admin\u{00A0}· Smile Dental"), "The card reads \(user.label)")
        for id in ["more.team", "more.help", "more.signOut", "account.deleteAccount"] + adminRows {
            XCTAssertTrue(app.buttons[id].exists, "Missing \(id)")
        }
        let team = app.buttons["more.team"]
        XCTAssertTrue(team.label.contains("3 people"), "Team reads \(team.label)")

        // Team arrives with MS-138; its placeholder is pushed and Back returns. A tap while Account is still sliding
        // in can be dropped by the navigation stack, so a second one follows if nothing opened.
        team.tap()
        let teamTitle = app.staticTexts["team.title"]
        if !teamTitle.waitForExistence(timeout: 2) { team.tap() }
        XCTAssertTrue(teamTitle.waitForExistence(timeout: 5), "Team did not open")
        app.buttons["team.back"].tap()

        // Keep changes nothing; Sign out ends on Sign in.
        app.buttons["more.signOut"].tap()
        XCTAssertTrue(app.staticTexts["signOut.title"].waitForExistence(timeout: 5), "No confirmation")
        XCTAssertEqual(app.staticTexts["signOut.message"].label, "You can sign in again with your email.")
        app.buttons["signOut.keep"].tap()
        XCTAssertTrue(app.staticTexts["signOut.title"].waitForNonExistence(timeout: 5), "Keep did not close it")
        XCTAssertTrue(app.staticTexts["more.title"].exists)

        app.buttons["more.signOut"].tap()
        let confirm = app.buttons["signOut.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.buttons["signin.submit"].waitForExistence(timeout: 5), "Sign in did not show")
    }

    /// Export CSV (MS-143): the export starts and the toast says where the link goes.
    @MainActor
    func testAnAdminExportsTheClinicsData() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting"]
        app.launch()
        openAccount(in: app)

        app.buttons["more.export"].tap()
        let toast = app.descendants(matching: .any)["toast"]
        XCTAssertTrue(toast.waitForExistence(timeout: 5), "No toast after Export CSV")
        XCTAssertTrue(toast.staticTexts["Export started"].exists)
        XCTAssertTrue(toast.staticTexts["We'll email it to sarah@smiledental.ca."].exists)
    }

    @MainActor
    func testStaffSeeTeamHelpAndSignOutOnly() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-staff"]
        app.launch()
        openAccount(in: app)

        let user = app.descendants(matching: .any)["more.user"]
        XCTAssertTrue(user.label.contains("Michael Reyes"), "The card reads \(user.label)")
        XCTAssertTrue(user.label.contains("Staff\u{00A0}· Smile Dental"), "The card reads \(user.label)")
        for id in ["more.team", "more.help", "more.signOut", "account.deleteAccount"] {
            XCTAssertTrue(app.buttons[id].exists, "Missing \(id)")
        }
        for id in adminRows {
            XCTAssertFalse(app.buttons[id].exists, "Staff see \(id)")
        }
    }

    /// Delete account (MS-164) as a member whose clinic keeps going: what stays, Keep, a wrong password under the field
    /// with nothing deleted, then the demo password, which deletes and ends on Sign in with the toast.
    @MainActor
    func testAMemberDeletesTheirAccountWithTheirPassword() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting"]
        app.launch()
        openAccount(in: app)

        let row = app.buttons["account.deleteAccount"]
        row.tap()
        let message = app.staticTexts["deleteAccount.message"]
        XCTAssertTrue(message.waitForExistence(timeout: 5), "No Delete account sheet")
        XCTAssertTrue(message.label.contains("Smile Dental keeps its stock and history"), "It reads \(message.label)")
        XCTAssertTrue(message.label.contains("Former teammate"), "It reads \(message.label)")
        XCTAssertFalse(app.buttons["deleteAccount.confirm"].isEnabled, "Delete account waits for the password")
        tapWhenReady(app.buttons["deleteAccount.cancel"])
        XCTAssertTrue(message.waitForNonExistence(timeout: 5), "Keep did not close it")

        row.tap()
        let password = app.secureTextFields["deleteAccount.password"].firstMatch
        XCTAssertTrue(password.waitForExistence(timeout: 5), "No password field")
        tapWhenReady(password)
        app.typeText("wrong")
        tapWhenReady(app.buttons["deleteAccount.confirm"])
        XCTAssertTrue(app.staticTexts["Wrong password."].waitForExistence(timeout: 5), "No inline password error")
        XCTAssertTrue(app.staticTexts["more.title"].exists, "A wrong password left Account")

        tapWhenReady(password)
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5) + "smiledental")
        tapWhenReady(app.buttons["deleteAccount.confirm"])
        let toast = app.descendants(matching: .any)["toast"]
        XCTAssertTrue(toast.waitForExistence(timeout: 5), "No toast after the deletion")
        XCTAssertTrue(toast.staticTexts["Account deleted"].exists)
        app.declineSavingPassword()
        XCTAssertTrue(app.buttons["signin.submit"].waitForExistence(timeout: 5), "Sign in did not show")
    }

    /// The only admin of a clinic with teammates is refused before the password and sent to Team.
    @MainActor
    func testTheOnlyAdminIsSentToTeam() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-demoDeletion", "onlyAdmin"]
        app.launch()
        openAccount(in: app)

        app.buttons["account.deleteAccount"].tap()
        let message = app.staticTexts["deleteAccount.message"]
        XCTAssertTrue(message.waitForExistence(timeout: 5), "No Delete account sheet")
        XCTAssertTrue(message.label.hasPrefix("You're the only admin of Smile Dental."), "It reads \(message.label)")
        XCTAssertFalse(app.secureTextFields["deleteAccount.password"].exists, "The only admin is asked for a password")
        XCTAssertFalse(app.buttons["deleteAccount.confirm"].exists, "The only admin can delete")
        tapWhenReady(app.buttons["deleteAccount.goToTeam"])
        XCTAssertTrue(app.staticTexts["team.title"].waitForExistence(timeout: 5), "Team did not open")
    }

    /// The clinic's only member reads what goes with the clinic.
    @MainActor
    func testTheOnlyMemberIsToldTheClinicGoes() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-demoDeletion", "clinic"]
        app.launch()
        openAccount(in: app)

        app.buttons["account.deleteAccount"].tap()
        let contents = app.staticTexts["deleteAccount.contents"]
        XCTAssertTrue(contents.waitForExistence(timeout: 5), "No list of what goes")
        XCTAssertEqual(
            contents.label, "29 products\u{00A0}· 64 history entries\u{00A0}· 1 invoice\u{00A0}· 1 invitation"
        )
        let message = app.staticTexts["deleteAccount.message"].label
        XCTAssertTrue(message.contains("the clinic is deleted with your account"), "It reads \(message)")
        XCTAssertTrue(app.secureTextFields["deleteAccount.password"].exists)
    }

    /// Taps once the element is on screen and can take the tap: a sheet still sliding in drops it.
    @MainActor
    private func tapWhenReady(_ element: XCUIElement) {
        let ready = NSPredicate(format: "exists == true AND hittable == true")
        wait(for: [expectation(for: ready, evaluatedWith: element)], timeout: 5)
        element.tap()
    }

    @MainActor
    private func openAccount(in app: XCUIApplication) {
        let account = app.buttons["home.header.account"]
        XCTAssertTrue(account.waitForExistence(timeout: 5), "Home has no account button")
        account.tap()
        XCTAssertTrue(app.staticTexts["more.title"].waitForExistence(timeout: 5), "Account did not open")
    }
}
