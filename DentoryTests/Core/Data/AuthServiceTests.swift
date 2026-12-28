import Foundation
import Supabase
import Testing
@testable import Dentory

struct AuthServiceTests {
    @Test func supabaseRefusalsBecomeFieldErrors() {
        #expect(SupabaseAuthService.appError(for: .api(
            message: "Invalid login credentials", errorCode: .invalidCredentials, underlyingData: Data(),
            underlyingResponse: HTTPURLResponse()
        )) == .wrongPassword)
        #expect(SupabaseAuthService.appError(for: .api(
            message: "User not found", errorCode: .userNotFound, underlyingData: Data(),
            underlyingResponse: HTTPURLResponse()
        )) == .unknownEmail)
        let missing = AuthError.sessionMissing
        #expect(SupabaseAuthService.appError(for: missing) == .unknown(missing.localizedDescription))
    }

    private func apiError(_ code: ErrorCode, _ message: String = "refused") -> AuthError {
        .api(message: message, errorCode: code, underlyingData: Data(), underlyingResponse: HTTPURLResponse())
    }

    @Test func aResetRequestIsRefusedOnlyForAMalformedAddressOrTooManyRequests() {
        #expect(SupabaseAuthService.resetRequestError(for: apiError(.validationFailed)) == .invalidEmail)
        #expect(SupabaseAuthService.resetRequestError(for: apiError(.overRequestRateLimit)) == .tooManyRequests)
        #expect(SupabaseAuthService.resetRequestError(for: apiError(.unexpectedFailure, "boom")) == .unknown("boom"))
        #expect(AppError.tooManyRequests == .validation(
            field: "email", message: "Too many requests. Wait a minute, then try again."
        ))
    }

    @Test func refusalsOnlyAKnownAddressGetsReadAsSent() {
        // An unknown address always gets 200, so these would tell that an account exists.
        #expect(SupabaseAuthService.resetRequestError(for: apiError(.overEmailSendRateLimit)) == nil)
        #expect(SupabaseAuthService.resetRequestError(for: apiError(.emailAddressNotAuthorized)) == nil)
    }

    @Test func anExpiredOrUsedResetLinkReadsAsNotFound() {
        #expect(SupabaseAuthService.resetLinkError(for: apiError(.otpExpired)) == .notFound)
        #expect(SupabaseAuthService.resetLinkError(for: apiError(.flowStateExpired)) == .notFound)
        #expect(SupabaseAuthService.resetLinkError(for: apiError(.unexpectedFailure, "boom")) == .unknown("boom"))
    }

    @Test func aRefusedNewPasswordShowsUnderThePasswordField() {
        #expect(SupabaseAuthService.newPasswordError(for: apiError(.samePassword)) == .samePassword)
        #expect(SupabaseAuthService.newPasswordError(for: apiError(.validationFailed)) == .longPassword)
        #expect(SupabaseAuthService.newPasswordError(for: apiError(.unexpectedFailure, "boom")) == .unknown("boom"))
        #expect(AppError.shortPassword == .validation(field: "password", message: "At least 8 characters."))
        #expect(AppError.longPassword == .validation(field: "password", message: "At most 72 characters."))
    }

    @Test func aWeakPasswordShowsItsReason() {
        func weak(_ reasons: [String]) -> AppError {
            SupabaseAuthService.newPasswordError(for: .weakPassword(message: "weak", reasons: reasons))
        }
        #expect(weak(["length"]) == .shortPassword)
        #expect(weak([]) == .shortPassword)
        #expect(weak(["characters"]) == .simplePassword)
        #expect(weak(["length", "pwned"]) == .leakedPassword)
        #expect(AppError.leakedPassword == .validation(
            field: "password", message: "This password is known from data leaks. Choose another one."
        ))
        #expect(AppError.simplePassword == .validation(
            field: "password", message: "Use a mix of letters, digits and symbols."
        ))
    }

    /// MS-111: the sign-in after a sign-up that brought no session ("Confirm email" on).
    @Test func aSignUpWithoutASessionExplainsWhatTheSignInFound() {
        func refusal(_ code: ErrorCode) -> AppError {
            SupabaseAuthService.signUpSignInError(for: apiError(code), email: "owner@newclinic.ca")
        }
        #expect(refusal(.emailNotConfirmed) == .validation(
            field: "email",
            message: "Confirm your email first. Open the link we sent to owner@newclinic.ca, then sign in."
        ))
        // Someone else's account, or a wrong password for one's own.
        #expect(refusal(.invalidCredentials) == .emailTaken)
        #expect(refusal(.overRequestRateLimit) == .unknown("refused"))
        let missing = AuthError.sessionMissing
        #expect(SupabaseAuthService.signUpSignInError(for: missing, email: "a@b.co")
            == .unknown(missing.localizedDescription))
    }

    private static let newAccount = Account(
        userID: UUID(uuidString: "00000000-0000-4000-8000-0000000000c1") ?? UUID(), email: "owner@newclinic.ca",
        fullName: "Dr. Sarah Mitchell"
    )

    /// Signing in, signing up and restoring land the same way: the clinic, the clinic step, or refused once revoked.
    @Test func aMemberLandsInTheirClinic() async throws {
        var signedOut = false
        let landing = try await SupabaseAuthService.landing(
            account: Self.newAccount, session: { .demo }, membershipState: { "active" }, signOut: { signedOut = true }
        )
        #expect(landing == .signedIn(.demo))
        #expect(!signedOut)
    }

    @Test func anAccountThatNeverHadAClinicKeepsItsSessionForTheClinicStep() async throws {
        var signedOut = false
        let landing = try await SupabaseAuthService.landing(
            account: Self.newAccount, session: { throw AppError.notFound }, membershipState: { "none" },
            signOut: { signedOut = true }
        )
        #expect(landing == .needsClinic(Self.newAccount))
        #expect(!signedOut)
    }

    @Test func anAccountThatLostItsClinicIsSignedOutAndRefused() async {
        for state in ["revoked", "invited"] {
            var signedOut = false
            do {
                _ = try await SupabaseAuthService.landing(
                    account: Self.newAccount, session: { throw AppError.notFound }, membershipState: { state },
                    signOut: { signedOut = true }
                )
                Issue.record("A \(state) account should be refused")
            } catch {
                #expect(error as? AppError == .forbidden)
            }
            #expect(signedOut, "\(state)")
        }
    }

    @Test func anOfflineLandingKeepsTheSessionAndTheError() async {
        var signedOut = false
        do {
            _ = try await SupabaseAuthService.landing(
                account: Self.newAccount, session: { throw AppError.network }, membershipState: { "none" },
                signOut: { signedOut = true }
            )
            Issue.record("An offline landing should throw")
        } catch {
            #expect(error as? AppError == .network)
        }
        #expect(!signedOut)
    }

    @Test func fieldErrorsCarryThePRDCopy() {
        #expect(AppError.unknownEmail == .validation(field: "email", message: "No account with this email."))
        #expect(AppError.wrongPassword == .validation(field: "password", message: "Wrong password."))
    }
}
