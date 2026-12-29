import Foundation
import Testing
@testable import Dentory

@MainActor
struct OnboardingViewModelTests {
    private func make(
        auth: FakeAuthService = FakeAuthService(),
        repository: FakeOnboardingRepository = FakeOnboardingRepository(),
        progress: InMemoryOnboardingProgress = InMemoryOnboardingProgress(),
        step: OnboardingViewModel.Step = .account,
        account: Account? = nil,
        clinicID: UUID? = nil,
        analytics: SpyAnalytics = SpyAnalytics(),
        signingOut: FakeSigningOut = FakeSigningOut()
    ) -> (OnboardingViewModel, SessionStore) {
        let store = SessionStore(auth: auth, state: .signedOut)
        let viewModel = OnboardingViewModel(
            auth: auth, repository: repository, sessionStore: store, progress: progress, signingOut: signingOut,
            analytics: analytics, locale: Locale(identifier: "en_CA"),
            timeZone: TimeZone(identifier: "America/Toronto") ?? .current,
            startingAt: step, account: account, clinicID: clinicID
        )
        return (viewModel, store)
    }

    @Test func continueNeedsANameAValidEmailAndEightCharacters() {
        let (viewModel, _) = make()
        viewModel.fullName = "Dr. Sarah Mitchell"
        viewModel.email = "sarah@clinic"
        viewModel.password = "smiledental"
        #expect(!viewModel.canContinueAccount)
        viewModel.email = "sarah@smiledental.ca"
        viewModel.password = "short"
        #expect(!viewModel.canContinueAccount)
        viewModel.password = "smiledental"
        #expect(viewModel.canContinueAccount)
    }

    /// A Continue disabled by a short password says why under the field; an empty one shows only the placeholder.
    @Test func thePasswordHintShowsWhileThePasswordIsTooShort() {
        let (viewModel, _) = make()
        #expect(viewModel.passwordHint == nil)
        viewModel.password = "smile"
        #expect(viewModel.passwordHint == "At least 8 characters")
        viewModel.password = "smiledental"
        #expect(viewModel.passwordHint == nil)
    }

    @Test func step1CreatesTheAccountAndMovesOn() async {
        let auth = FakeAuthService()
        let (viewModel, store) = make(auth: auth)
        viewModel.fullName = " Dr. Sarah Mitchell "
        viewModel.email = " Sarah@SmileDental.ca "
        viewModel.password = "smiledental"
        await viewModel.createAccount()
        #expect(auth.signUps.first?.email == "sarah@smiledental.ca")
        #expect(auth.signUps.first?.fullName == "Dr. Sarah Mitchell")
        #expect(viewModel.step == .clinic)
        if case .needsClinic = store.state {} else { Issue.record("Store should wait for the clinic") }
    }

    @Test func aTakenEmailShowsUnderTheEmailField() async {
        let auth = FakeAuthService()
        auth.signUpResult = .failure(AppError.emailTaken)
        let (viewModel, _) = make(auth: auth)
        viewModel.fullName = "Sarah"
        viewModel.email = "sarah@smiledental.ca"
        viewModel.password = "smiledental"
        await viewModel.createAccount()
        #expect(viewModel.emailError == "An account with this email already exists. Sign in instead.")
        #expect(viewModel.step == .account)
    }

    /// With "Confirm email" on, step 1 waits for the link instead of moving to a clinic step that would be refused.
    @Test func anAddressToConfirmStaysOnStep1WithTheReasonUnderTheEmail() async {
        let auth = FakeAuthService()
        auth.signUpResult = .failure(AppError.confirmEmail("owner@newclinic.ca"))
        let (viewModel, store) = make(auth: auth)
        viewModel.fullName = "Dr. Sarah Mitchell"
        viewModel.email = "owner@newclinic.ca"
        viewModel.password = "smiledental"
        await viewModel.createAccount()
        #expect(viewModel.emailError
            == "Confirm your email first. Open the link we sent to owner@newclinic.ca, then sign in.")
        #expect(viewModel.generalError == nil)
        #expect(viewModel.step == .account)
        #expect(store.state == .signedOut)
    }

    /// A known address with its own password signs in: to its clinic when it has one, not to a second clinic step.
    @Test func aKnownAccountWithAClinicSignsInFromStep1() async {
        let auth = FakeAuthService()
        auth.signUpResult = .success(.signedIn(.demo))
        let analytics = SpyAnalytics()
        let (viewModel, store) = make(auth: auth, analytics: analytics)
        viewModel.fullName = "Dr. Sarah Mitchell"
        viewModel.email = "sarah@smiledental.ca"
        viewModel.password = "smiledental"
        await viewModel.createAccount()
        #expect(store.state == .signedIn(.demo))
        #expect(viewModel.step == .account, "The root view shows the clinic's tabs")
        #expect(viewModel.emailError == nil && viewModel.generalError == nil)
        #expect(analytics.events.isEmpty)
    }

    @Test func aRefusedAddressShowsUnderItsRow() async {
        let repository = FakeOnboardingRepository()
        repository.inviteResult = .failure(
            AppError.validation(field: "priya@newclinic.ca", message: "priya@newclinic.ca is already on the team")
        )
        let (viewModel, _) = make(repository: repository, step: .invite, clinicID: Session.demo.clinicID)
        viewModel.invites[0].email = " Priya@NewClinic.ca "
        viewModel.invites[1].email = "kim@newclinic.ca"
        await viewModel.sendInvites()
        #expect(viewModel.invites[0].error == "priya@newclinic.ca is already on the team")
        #expect(viewModel.invites[1].error == nil)
        #expect(viewModel.generalError == nil)
        #expect(!viewModel.isFinished)
        viewModel.invites[0].email = "priya2@newclinic.ca"
        repository.inviteResult = .success(2)
        await viewModel.sendInvites()
        #expect(viewModel.isFinished)
    }

    @Test func theCountryDefaultsToTheDevice() {
        let (viewModel, _) = make()
        #expect(viewModel.country?.code == "CA")
        #expect(viewModel.countries.contains { $0.code == "US" })
    }

    @Test func step2CreatesTheClinicRemembersStep3AndRefreshesTheSession() async {
        let auth = FakeAuthService(storedSession: .demo)
        let repository = FakeOnboardingRepository()
        let progress = InMemoryOnboardingProgress()
        let account = Account(userID: UUID(), email: "sarah@smiledental.ca", fullName: "Sarah")
        let analytics = SpyAnalytics()
        let (viewModel, store) = make(
            auth: auth, repository: repository, progress: progress, step: .clinic, account: account,
            analytics: analytics
        )
        #expect(viewModel.email == "sarah@smiledental.ca")
        viewModel.clinicName = "Smile Dental"
        viewModel.city = "Toronto"
        viewModel.logoData = Data([1, 2, 3])
        #expect(viewModel.canCreateClinic)
        await viewModel.createClinic()
        #expect(repository.clinics.first?.country == "CA")
        #expect(repository.clinics.first?.timeZone == "America/Toronto")
        #expect(repository.clinics.first?.fullName == "Sarah")
        #expect(repository.logos == [Session.demo.clinicID])
        #expect(progress.pendingInviteClinicID() == Session.demo.clinicID, "Step 3 is remembered for a relaunch")
        #expect(store.state == .signedIn(.demo))
        #expect(viewModel.step == .invite)
        #expect(analytics.events == [.clinicCreated], "MS-147: once the clinic exists, never its name")
    }

    // MARK: Step 2's ways out (decisions log, 2026-12-28)

    private static let lena = Account(userID: UUID(), email: "lena@newclinic.ca", fullName: "Dr. Lena Park")

    /// Sign out from the clinic step clears the device as Account's does, with no question, since nothing can be
    /// waiting to sync without a clinic, and forgets any pending step first.
    @Test func signOutOnTheClinicStepClearsTheDeviceAndThePendingStep() async {
        let progress = InMemoryOnboardingProgress(pending: UUID())
        let signingOut = FakeSigningOut()
        var pendingWasForgotten = false
        signingOut.onSignOut = { pendingWasForgotten = progress.pendingInviteClinicID() == nil }
        let analytics = SpyAnalytics()
        let (viewModel, _) = make(
            progress: progress, step: .clinic, account: Self.lena, analytics: analytics, signingOut: signingOut
        )
        await viewModel.signOut()
        #expect(signingOut.signOutCount == 1)
        #expect(pendingWasForgotten, "The pending step is forgotten before the session ends")
        #expect(progress.pendingInviteClinicID() == nil)
        #expect(viewModel.isSigningOut)
        #expect(!viewModel.canCreateClinic, "No clinic is created while signing out")
        #expect(analytics.events.isEmpty)
    }

    @Test func signOutRunsOnce() async {
        let signingOut = FakeSigningOut()
        let (viewModel, _) = make(step: .clinic, account: Self.lena, signingOut: signingOut)
        await viewModel.signOut()
        await viewModel.signOut()
        #expect(signingOut.signOutCount == 1)
    }

    /// While Create clinic is on its way, neither Sign out nor Delete account starts, so the clinic is never made for
    /// an account that is leaving.
    @Test func neitherWayOutStartsWhileTheClinicIsBeingCreated() async {
        let repository = FakeOnboardingRepository()
        repository.holdsClinic = true
        let signingOut = FakeSigningOut()
        let (viewModel, _) = make(
            auth: FakeAuthService(storedSession: .demo), repository: repository, step: .clinic, account: Self.lena,
            signingOut: signingOut
        )
        viewModel.clinicName = "Park Dental"
        viewModel.city = "Toronto"
        let creating = Task { await viewModel.createClinic() }
        for _ in 0..<1_000 where repository.clinics.isEmpty {
            await Task.yield()
        }
        #expect(viewModel.isSubmitting)
        await viewModel.signOut()
        viewModel.askToDeleteAccount()
        #expect(signingOut.signOutCount == 0)
        #expect(!viewModel.isDeletingAccount)
        repository.releaseClinic()
        await creating.value
        #expect(viewModel.step == .invite)
    }

    @Test func deleteAccountOpensTheAccountsSheetAndKeepClosesIt() {
        let signingOut = FakeSigningOut()
        let (viewModel, _) = make(step: .clinic, account: Self.lena, signingOut: signingOut)
        #expect(!viewModel.isDeletingAccount)
        viewModel.askToDeleteAccount()
        #expect(viewModel.isDeletingAccount)
        viewModel.keepAccount()
        #expect(!viewModel.isDeletingAccount)
        #expect(signingOut.signOutCount == 0, "Opening the sheet deletes and signs out nothing")
    }

    @Test func step3SendsOnlyFilledRowsAndFlagsBadOnes() async {
        let repository = FakeOnboardingRepository()
        repository.inviteResult = .success(2)
        let progress = InMemoryOnboardingProgress(pending: Session.demo.clinicID)
        let analytics = SpyAnalytics()
        let (viewModel, _) = make(
            repository: repository, progress: progress, step: .invite, clinicID: Session.demo.clinicID,
            analytics: analytics
        )
        viewModel.invites[0].email = "priya@smiledental.ca"
        viewModel.invites[1].email = "not an email"
        await viewModel.sendInvites()
        #expect(viewModel.invites[1].error == "Enter a valid email")
        #expect(repository.invites.isEmpty)

        viewModel.invites[1].email = ""
        viewModel.addInviteRow()
        viewModel.invites[2].email = "Kim@SmileDental.ca"
        viewModel.invites[2].role = .admin
        await viewModel.sendInvites()
        #expect(repository.invites.first?.invites == [
            TeamInvite(email: "priya@smiledental.ca", role: .staff),
            TeamInvite(email: "kim@smiledental.ca", role: .admin)
        ])
        #expect(viewModel.isFinished)
        #expect(viewModel.completionMessage == "Invitations sent\u{00A0}· They get a link by email.")
        #expect(progress.pendingInviteClinicID() == nil)
        #expect(analytics.events == [.onboardingFinished(invitations: 2)], "Only the send that went out")
        #expect(analytics.events.first?.name.rawValue == "onboard.sendInvites")
    }

    @Test func skipClearsThePendingStepWithoutInviting() async {
        let repository = FakeOnboardingRepository()
        let progress = InMemoryOnboardingProgress(pending: Session.demo.clinicID)
        let analytics = SpyAnalytics()
        let (viewModel, _) = make(
            repository: repository, progress: progress, step: .invite, clinicID: Session.demo.clinicID,
            analytics: analytics
        )
        viewModel.skipInvites()
        #expect(analytics.events.map(\.name) == [.skipInvites])
        #expect(viewModel.isFinished)
        #expect(viewModel.completionMessage == nil)
        #expect(repository.invites.isEmpty)
        #expect(progress.pendingInviteClinicID() == nil)
    }

    @Test func emailShapes() {
        #expect(OnboardingViewModel.looksLikeEmail("a@b.co"))
        #expect(!OnboardingViewModel.looksLikeEmail("a@b"))
        #expect(!OnboardingViewModel.looksLikeEmail("@b.co"))
        #expect(!OnboardingViewModel.looksLikeEmail("a b@c.co"))
    }
}
