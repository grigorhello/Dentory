import Foundation
import Supabase

/// Sign in, sign up, sign out and session restore. Returns the app's `Session`, never Supabase types.
protocol AuthServicing: Sendable {
    /// What the device holds: nothing, a session, or a user who has not created a clinic yet. Throws
    /// `AppError.forbidden` when the stored user's membership was revoked; the device session is dropped.
    func restore() async throws -> RestoredSession
    /// Throws `AppError.validation(field: "email" | "password", …)` with the PRD copy for a refused
    /// sign-in, `AppError.forbidden` when the account lost its membership. An account that never had a clinic
    /// keeps its session and lands at admin sign-up's clinic step (MS-111).
    func signIn(email: String, password: String) async throws -> AccountSession
    /// Creates the auth user (admin sign-up step 1). Throws `AppError.emailTaken` for a known address and
    /// `AppError.confirmEmail` while the address waits for its confirmation link. When the project confirms emails, a
    /// known address with its own password signs in instead, to its clinic or to the clinic step.
    func signUp(fullName: String, email: String, password: String) async throws -> AccountSession
    func signOut() async throws
    /// Emails a password reset link (MS-113). Succeeds the same way for an unknown address, so the screen
    /// never tells who has an account. Throws `AppError.validation(field: "email", …)` for a malformed
    /// address or too many requests.
    func sendPasswordReset(email: String) async throws
    /// Opens the reset link on a client that keeps nothing, so the account signed in on this device stays signed in
    /// (security review F4). Throws `AppError.notFound` when the link has expired or was already used.
    func verifyPasswordReset(tokenHash: String) async throws -> PasswordReset
    /// Sets the password of the link's account, still without touching the device's session, and returns the
    /// recovery session as it stands after. Throws `AppError.validation(field: "password", …)` when the server
    /// refuses the password, `AppError.notFound` when the recovery session has expired.
    func updatePassword(_ password: String, for reset: PasswordReset) async throws -> PasswordReset
    /// Signs the link's account in on this device, once its new password is saved.
    func signIn(with reset: PasswordReset) async throws
}

extension AppError {
    static let unknownEmail = AppError.validation(field: "email", message: "No account with this email.")
    static let wrongPassword = AppError.validation(field: "password", message: "Wrong password.")
    static let emailTaken = AppError.validation(
        field: "email", message: "An account with this email already exists. Sign in instead."
    )
    /// Sign-up while the project confirms emails: no session until the link in the confirmation email is opened.
    static func confirmEmail(_ email: String) -> AppError {
        .validation(
            field: "email", message: "Confirm your email first. Open the link we sent to \(email), then sign in."
        )
    }
    static let invalidEmail = AppError.validation(field: "email", message: "Enter a valid email address.")
    static let tooManyRequests = AppError.validation(
        field: "email", message: "Too many requests. Wait a minute, then try again."
    )
    static let shortPassword = AppError.validation(field: "password", message: "At least 8 characters.")
    static let longPassword = AppError.validation(field: "password", message: "At most 72 characters.")
    static let leakedPassword = AppError.validation(
        field: "password", message: "This password is known from data leaks. Choose another one."
    )
    static let simplePassword = AppError.validation(
        field: "password", message: "Use a mix of letters, digits and symbols."
    )
    static let samePassword = AppError.validation(
        field: "password", message: "Choose a new password, not the current one."
    )
}

struct SupabaseAuthService: AuthServicing {
    let client: SupabaseClient
    /// Where the reset email's link points: `dentory://reset-password` on the local stack, the universal
    /// `https://app.dentory.ca/reset-password` for the hosted project (MS-100 D12). The email template adds
    /// `?token_hash=…&type=recovery` (`supabase/templates/recovery.html`). Nil leaves it to the project's site URL.
    let passwordResetRedirect: URL?
    /// A client for one reset link that keeps its session in memory only, so opening the link never replaces the
    /// session stored on the device (security review F4).
    var makeLinkClient: @Sendable () -> SupabaseClient = { SupabaseClientProvider.makeLinkClient() }

    func restore() async throws -> RestoredSession {
        guard let stored = client.auth.currentSession else { return .none }
        switch try await landing(for: stored.user) {
        case .signedIn(let session): return .signedIn(session)
        case .needsClinic(let account): return .needsClinic(account)
        }
    }

    func signUp(fullName: String, email: String, password: String) async throws -> AccountSession {
        let response: AuthResponse
        do {
            response = try await client.auth.signUp(
                email: email, password: password, data: ["full_name": .string(fullName)]
            )
        } catch let error as AuthError {
            throw Self.appError(for: error)
        } catch {
            throw AppError(error)
        }
        if response.session != nil {
            return .needsClinic(
                Account(userID: response.user.id, email: response.user.email ?? email, fullName: fullName)
            )
        }
        // With "Confirm email" on, a new address gets no session, and a known one the same answer without an error;
        // signing in tells them apart, and lets someone who left before the clinic step carry on.
        let user: User
        do {
            user = try await client.auth.signIn(email: email, password: password).user
        } catch let error as AuthError {
            throw Self.signUpSignInError(for: error, email: email)
        } catch {
            throw AppError(error)
        }
        return try await landing(for: user)
    }

    /// `membership_state()`: "active", "none", or the latest non-active status.
    private func membershipState() async throws -> String {
        do {
            return try await client.rpc("membership_state").execute().value
        } catch {
            throw AppError(error)
        }
    }

    func signIn(email: String, password: String) async throws -> AccountSession {
        let user: User
        do {
            user = try await client.auth.signIn(email: email, password: password).user
        } catch let error as AuthError {
            throw Self.appError(for: error)
        } catch {
            throw AppError(error)
        }
        return try await landing(for: user)
    }

    /// Where a user the server just vouched for lands: their clinic, or admin sign-up's clinic step when they never had
    /// one (MS-111). Someone who lost theirs is signed out here and refused.
    private func landing(for user: User) async throws -> AccountSession {
        let account = Account(
            userID: user.id, email: user.email ?? "", fullName: user.userMetadata["full_name"]?.stringValue ?? ""
        )
        return try await Self.landing(
            account: account,
            session: { try await session(for: user) },
            membershipState: { try await membershipState() },
            signOut: { try? await client.auth.signOut() }
        )
    }

    static func landing(
        account: Account,
        session: () async throws -> Session,
        membershipState: () async throws -> String,
        signOut: () async -> Void
    ) async throws -> AccountSession {
        do {
            return .signedIn(try await session())
        } catch AppError.notFound {
            // The server says whether this user never had a clinic (`none`) or lost one (`revoked`, `invited`);
            // the memberships table itself hides rows of clinics one no longer belongs to.
            guard try await membershipState() == "none" else {
                await signOut()
                throw AppError.forbidden
            }
            return .needsClinic(account)
        }
    }

    /// The sign-in that follows a sign-up without a session: an address still to be confirmed waits for its link
    /// (under the email field, not as a permission error at the clinic step), and a password that does not match
    /// means the address is someone's existing account.
    static func signUpSignInError(for error: AuthError, email: String) -> AppError {
        guard case .api(_, let code, _, _) = error else { return appError(for: error) }
        switch code {
        case .emailNotConfirmed: return .confirmEmail(email)
        case .invalidCredentials: return .emailTaken
        default: return appError(for: error)
        }
    }

    /// Supabase answers a wrong password and an unknown email alike (`invalid_credentials`), so both
    /// show under the password field; `user_not_found` is the one case it names the email.
    static func appError(for error: AuthError) -> AppError {
        if case .weakPassword(_, let reasons) = error { return weakPasswordError(reasons: reasons) }
        guard case .api(_, let code, _, _) = error else { return AppError(error) }
        switch code {
        case .userNotFound: return .unknownEmail
        case .invalidCredentials: return .wrongPassword
        case .emailNotConfirmed: return .validation(field: "email", message: "Confirm your email first.")
        case .userAlreadyExists, .emailExists: return .emailTaken
        case .samePassword: return .samePassword
        default: return .unknown(error.localizedDescription)
        }
    }

    /// This device only: the member stays signed in on their other devices (PRD §6.1, MS-110).
    func signOut() async throws {
        do {
            try await client.auth.signOut(scope: .local)
        } catch {
            throw AppError(error)
        }
    }

    func sendPasswordReset(email: String) async throws {
        do {
            try await client.auth.resetPasswordForEmail(email, redirectTo: passwordResetRedirect)
        } catch let error as AuthError {
            if let refusal = Self.resetRequestError(for: error) { throw refusal }
        } catch {
            throw AppError(error)
        }
    }

    func verifyPasswordReset(tokenHash: String) async throws -> PasswordReset {
        let response: AuthResponse
        do {
            response = try await makeLinkClient().auth.verifyOTP(tokenHash: tokenHash, type: .recovery)
        } catch let error as AuthError {
            throw Self.resetLinkError(for: error)
        } catch {
            throw AppError(error)
        }
        guard let session = response.session else { throw AppError.notFound }
        return PasswordReset(session: session)
    }

    func updatePassword(_ password: String, for reset: PasswordReset) async throws -> PasswordReset {
        let link = makeLinkClient()
        do {
            try await link.auth.setSession(accessToken: reset.accessToken, refreshToken: reset.refreshToken)
        } catch let error as AuthError {
            throw Self.resetLinkError(for: error)
        } catch {
            throw AppError(error)
        }
        do {
            try await link.auth.update(user: UserAttributes(password: password))
        } catch let error as AuthError {
            throw Self.newPasswordError(for: error)
        } catch {
            throw AppError(error)
        }
        // A recovery session that had expired was refreshed by `setSession`, which spent the old refresh token.
        return link.auth.currentSession.map(PasswordReset.init(session:)) ?? reset
    }

    func signIn(with reset: PasswordReset) async throws {
        do {
            try await client.auth.setSession(accessToken: reset.accessToken, refreshToken: reset.refreshToken)
        } catch let error as AuthError {
            throw Self.resetLinkError(for: error)
        } catch {
            throw AppError(error)
        }
    }

    /// `POST /recover` answers an unknown address with 200 before any limit applies, so a refusal only a known
    /// address can get (its own email limit, a recipient the project's mailer may not reach) reads as sent: the
    /// screen must not tell who has an account (MS-113). What it refuses for every address is a malformed one
    /// and a burst of requests from this device. Nil means the confirmation shows.
    static func resetRequestError(for error: AuthError) -> AppError? {
        guard case .api(_, let code, _, _) = error else { return AppError(error) }
        switch code {
        case .validationFailed: return .invalidEmail
        case .overRequestRateLimit: return .tooManyRequests
        case .overEmailSendRateLimit, .emailAddressNotAuthorized: return nil
        default: return .unknown(error.localizedDescription)
        }
    }

    /// `PUT /user` refuses a new password as weak (with reasons), as the current one, or past 72 bytes
    /// (`validation_failed`); every refusal shows under the field in the app's own words.
    static func newPasswordError(for error: AuthError) -> AppError {
        if case .api(_, .validationFailed, _, _) = error { return .longPassword }
        return appError(for: error)
    }

    /// supabase-swift reports `weak_password` as its own case, with GoTrue's reasons: `length`, `characters`
    /// (the project's character rules) and `pwned` (leaked-password protection).
    static func weakPasswordError(reasons: [String]) -> AppError {
        if reasons.contains("pwned") { return .leakedPassword }
        if reasons.contains("characters") { return .simplePassword }
        return .shortPassword
    }

    /// An expired link and a used one both answer `otp_expired`; the screen offers a new link for either, and for a
    /// recovery session that ran out before the password was saved.
    static func resetLinkError(for error: AuthError) -> AppError {
        if case .sessionMissing = error { return .notFound }
        guard case .api(_, let code, _, _) = error else { return AppError(error) }
        switch code {
        case .otpExpired, .flowStateExpired, .flowStateNotFound, .sessionNotFound, .sessionExpired,
             .refreshTokenNotFound, .refreshTokenAlreadyUsed:
            return .notFound
        default: return .unknown(error.localizedDescription)
        }
    }

    private func session(for user: User) async throws -> Session {
        let row: MembershipRow
        do {
            row = try await client
                .from("memberships")
                .select(
                    "role, full_name, clinic:clinics(id, name, currency, time_zone, subscription_status, trial_ends_at)"
                )
                .eq("user_id", value: user.id.uuidString)
                .eq("status", value: "active")
                .limit(1)
                .single()
                .execute()
                .value
        } catch {
            throw AppError(error)
        }
        return Session(
            userID: user.id,
            email: user.email ?? "",
            fullName: row.fullName,
            clinicID: row.clinic.id,
            clinicName: row.clinic.name,
            role: row.role,
            currency: row.clinic.currency,
            timeZone: row.clinic.timeZone,
            subscriptionStatus: row.clinic.subscriptionStatus,
            trialEndsAt: row.clinic.trialEndsAt
        )
    }

}

extension PasswordReset {
    /// The recovery session a reset link opened.
    nonisolated init(session: Auth.Session) {
        self.init(
            userID: session.user.id,
            email: session.user.email ?? "",
            accessToken: session.accessToken,
            refreshToken: session.refreshToken
        )
    }
}

/// The membership row with its clinic, as the select above shapes it.
nonisolated struct MembershipRow: Decodable {
    let role: MembershipRole
    let fullName: String
    let clinic: MembershipClinicRow
}

nonisolated struct MembershipClinicRow: Decodable {
    let id: UUID
    let name: String
    let currency: String
    let timeZone: String
    let subscriptionStatus: SubscriptionStatus
    let trialEndsAt: Date
}
