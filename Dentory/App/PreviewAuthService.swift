import Foundation

/// Signs in the demo clinic's people with the seed password (MS-109), and `lena@newclinic.ca`, an account that never
/// made its clinic, at admin sign-up's clinic step (MS-111); anything else is refused the way Supabase would. Sign-up
/// creates an account in memory; `DemoOnboardingRepository` then sets the session.
final class PreviewAuthService: AuthServicing, @unchecked Sendable {
    var session: Session?
    var account: Account?
    /// Accounts the demo invitation flow created: address to the password set and the session it yields.
    private var registered: [String: (password: String, session: Session)] = [:]
    static let demoPassword = "smiledental"
    static let demoEmails = ["sarah@smiledental.ca", "michael@smiledental.ca"]
    /// Sign-up step 1 done, then the app closed: no clinic yet, so Sign in resumes at the clinic step.
    static let noClinicAccount = Account(userID: UUID(), email: "lena@newclinic.ca", fullName: "Dr. Lena Park")
    /// The one reset link that works without a server; any other token hash reads as expired.
    static let demoResetToken = "demo-reset"

    init(session: Session?) {
        self.session = session
    }

    func restore() async throws -> RestoredSession {
        if let session { return .signedIn(session) }
        if let account { return .needsClinic(account) }
        return .none
    }

    func register(email: String, password: String, session: Session) {
        registered[email.lowercased()] = (password, session)
    }

    func signIn(email: String, password: String) async throws -> AccountSession {
        try await Task.sleep(for: .milliseconds(400))
        if let account = registered[email.lowercased()] {
            guard password == account.password else { throw AppError.wrongPassword }
            session = account.session
            return .signedIn(account.session)
        }
        if email.lowercased() == Self.noClinicAccount.email {
            guard password == Self.demoPassword else { throw AppError.wrongPassword }
            account = Self.noClinicAccount
            return .needsClinic(Self.noClinicAccount)
        }
        guard Self.demoEmails.contains(email.lowercased()) else { throw AppError.unknownEmail }
        guard password == Self.demoPassword else { throw AppError.wrongPassword }
        // Kept, as Supabase keeps it, so the member checks on later screens find the demo admin signed in (MS-138).
        session = .demo
        return .signedIn(.demo)
    }

    func signUp(fullName: String, email: String, password: String) async throws -> AccountSession {
        try await Task.sleep(for: .milliseconds(300))
        let known = Self.demoEmails + [Self.noClinicAccount.email]
        guard !known.contains(email.lowercased()) else { throw AppError.emailTaken }
        let account = Account(userID: UUID(), email: email, fullName: fullName)
        self.account = account
        return .needsClinic(account)
    }

    func signOut() async throws {
        session = nil
        account = nil
    }

    /// Like Supabase: the same answer for a known and an unknown address; only a malformed one is refused.
    func sendPasswordReset(email: String) async throws {
        try await Task.sleep(for: .milliseconds(300))
        guard email.contains("@") else { throw AppError.invalidEmail }
    }

    /// The good link belongs to the demo admin; the device's session stays as it is (F4).
    func verifyPasswordReset(tokenHash: String) async throws -> PasswordReset {
        try await Task.sleep(for: .milliseconds(300))
        guard tokenHash == Self.demoResetToken else { throw AppError.notFound }
        return PasswordReset(
            userID: Session.demo.userID, email: Session.demo.email, accessToken: "demo", refreshToken: "demo"
        )
    }

    func updatePassword(_ password: String, for reset: PasswordReset) async throws -> PasswordReset {
        try await Task.sleep(for: .milliseconds(300))
        guard password.count >= 8 else { throw AppError.shortPassword }
        return reset
    }

    /// The demo admin, once the new password is saved.
    func signIn(with reset: PasswordReset) async throws {
        session = .demo
        account = nil
    }
}

extension PreviewAuthService {
    /// The demo admin or Staff member signed in, or no one; `-onboarding clinic` resumes admin sign-up at step 2 with
    /// a new account (screenshots).
    static func demo(signedIn: Bool, role: MembershipRole, onboarding: String?) -> PreviewAuthService {
        var session = Session.demo(role: role)
        session.trialEndsAt = DemoTrial.launched?.trialEndsAt
        let auth = PreviewAuthService(session: signedIn ? session : nil)
        if onboarding == "clinic" {
            auth.session = nil
            auth.account = Account(
                userID: Session.demo.userID, email: "owner@newclinic.ca", fullName: "Dr. Sarah Mitchell"
            )
        }
        return auth
    }
}
