import Foundation
import Testing
@testable import Dentory

/// Delete account (MS-164): the three cases the server decides, the password, offline, the refusals, and the device
/// cleared once the account is gone.
@MainActor
struct DeleteAccountViewModelTests {
    private struct Made {
        let viewModel: DeleteAccountViewModel
        let repository: FakeAccountDeletionRepository
        let signingOut: FakeSigningOut
        let network: FixedNetworkMonitor
        let toasts: ToastRecorder
    }

    /// The toasts the view model asked for, in order.
    private final class ToastRecorder {
        var shown: [String] = []
    }

    private func make(
        _ preview: AccountDeletionPreview = AccountDeletionPreview(scope: .member, clinicName: "Smile Dental"),
        deleteResult: Result<Void, Error> = .success(()),
        isConnected: Bool = true
    ) -> Made {
        let repository = FakeAccountDeletionRepository(preview: preview, deleteResult: deleteResult)
        let signingOut = FakeSigningOut()
        let network = FixedNetworkMonitor(isConnected: isConnected)
        let toasts = ToastRecorder()
        let viewModel = DeleteAccountViewModel(
            repository: repository, networkMonitor: network, signingOut: signingOut,
            announce: { toasts.shown.append($0) }
        )
        return Made(
            viewModel: viewModel, repository: repository, signingOut: signingOut, network: network, toasts: toasts
        )
    }

    private static let soloClinic = AccountDeletionPreview(
        scope: .clinic(.init(products: 29, history: 64, invoices: 1, invitations: 0, hasSubscription: true)),
        clinicName: "Solo Dental"
    )

    // MARK: The three cases

    @Test func aMemberIsToldTheClinicKeepsItsHistoryUnderFormerTeammate() async {
        let made = make()
        #expect(made.viewModel.message == nil, "Nothing is said before the server answers")
        await made.viewModel.load()
        #expect(made.viewModel.message == "Your login, name and email are deleted. Smile Dental keeps its stock and "
            + "history, and what you recorded stays under \"Former teammate\". This can't be undone.")
        #expect(made.viewModel.asksForPassword)
        #expect(made.viewModel.contentsLine == nil)
        #expect(made.viewModel.subscriptionLine == nil)
    }

    @Test func theOnlyAdminIsRefusedBeforeThePasswordIsAsked() async {
        let made = make(AccountDeletionPreview(scope: .onlyAdmin, clinicName: "Smile Dental"))
        await made.viewModel.load()
        #expect(made.viewModel.message == "You're the only admin of Smile Dental. Make another teammate an admin in "
            + "Team first, then delete your account.")
        #expect(made.viewModel.asksForPassword == false)
        made.viewModel.password = "smiledental"
        #expect(made.viewModel.canDelete == false, "No delete for the only admin, whatever is typed")
        await made.viewModel.delete()
        #expect(made.repository.passwords.isEmpty)
    }

    @Test func theOnlyMemberIsToldTheClinicGoesWithWhatItHolds() async {
        let made = make(Self.soloClinic)
        await made.viewModel.load()
        #expect(made.viewModel.message?.hasPrefix("You're the only member of Solo Dental, so the clinic is deleted "
            + "with your account") == true)
        #expect(made.viewModel.message?.hasSuffix("This can't be undone.") == true)
        #expect(made.viewModel.contentsLine == "29 products\u{00A0}· 64 history entries\u{00A0}· 1 invoice",
                "Zeros left out, one in the singular")
        #expect(made.viewModel.subscriptionLine != nil)
        #expect(made.viewModel.asksForPassword)
    }

    @Test func anAccountWithoutAClinicLosesOnlyItsLogin() async {
        let made = make(AccountDeletionPreview(scope: .member, clinicName: nil))
        await made.viewModel.load()
        #expect(made.viewModel.message == "Your login, name and email are deleted. This can't be undone.")
    }

    // MARK: Deleting

    @Test func deletingNeedsAPassword() async {
        let made = make()
        await made.viewModel.load()
        #expect(made.viewModel.canDelete == false)
        made.viewModel.password = "smiledental"
        #expect(made.viewModel.canDelete)
    }

    @Test func theRightPasswordDeletesThenClearsTheDeviceThenSaysSo() async {
        let made = make(Self.soloClinic)
        await made.viewModel.load()
        made.viewModel.password = "smiledental"
        made.repository.onDelete = {
            #expect(made.signingOut.signOutCount == 0, "The device is cleared after, never before")
        }
        await made.viewModel.delete()
        #expect(made.repository.passwords == ["smiledental"])
        #expect(made.signingOut.signOutCount == 1, "Cleared as Sign out clears it")
        #expect(made.toasts.shown == ["Account deleted"])
        #expect(made.viewModel.generalError == nil)
    }

    @Test func aWrongPasswordShowsUnderTheFieldAndDeletesNothing() async {
        let made = make(deleteResult: .failure(AppError.wrongPassword))
        await made.viewModel.load()
        made.viewModel.password = "wrong"
        await made.viewModel.delete()
        #expect(made.viewModel.passwordError == "Wrong password.")
        #expect(made.viewModel.generalError == nil)
        #expect(made.signingOut.signOutCount == 0)
        #expect(made.toasts.shown.isEmpty)
        made.viewModel.password = "smiledental"
        #expect(made.viewModel.passwordError == nil, "Typing clears the error")
    }

    @Test func offlineNothingIsSentOrQueued() async {
        let made = make(isConnected: false)
        await made.viewModel.load()
        made.viewModel.password = "smiledental"
        await made.viewModel.delete()
        #expect(made.repository.passwords.isEmpty, "Never sent offline")
        #expect(made.viewModel.generalError == "You're offline. Connect to delete your account.")
        #expect(made.signingOut.signOutCount == 0)
        made.network.isConnected = true
        await made.viewModel.delete()
        #expect(made.repository.passwords == ["smiledental"], "Sent once the connection is back")
    }

    @Test func aLostConnectionReadsAsOffline() async {
        let made = make(deleteResult: .failure(AppError.network))
        await made.viewModel.load()
        made.viewModel.password = "smiledental"
        await made.viewModel.delete()
        #expect(made.viewModel.generalError == "You're offline. Connect to delete your account.")
        #expect(made.signingOut.signOutCount == 0)
    }

    @Test func aFailureSaysToTryAgainAndKeepsThePassword() async {
        let made = make(deleteResult: .failure(AppError.unknown("The server answered 500")))
        await made.viewModel.load()
        made.viewModel.password = "smiledental"
        await made.viewModel.delete()
        #expect(made.viewModel.generalError == "Couldn't delete your account. Try again.")
        #expect(made.viewModel.password == "smiledental")
        #expect(made.signingOut.signOutCount == 0)
    }

    @Test func theServerRefusingTheOnlyAdminBringsTheSheetUpToDate() async {
        let sentence = "You're the only admin of Smile Dental. Make another teammate an admin in Team first, then "
            + "delete your account."
        let made = make(deleteResult: .failure(AppError.refusal(sentence)))
        await made.viewModel.load()
        made.viewModel.password = "smiledental"
        // Dr. Kim stepped down meanwhile: the server refuses, and the case read again is the only admin's.
        made.repository.previewResult = .success(AccountDeletionPreview(scope: .onlyAdmin, clinicName: "Smile Dental"))
        await made.viewModel.delete()
        #expect(made.repository.previewCount == 2, "The case is read again")
        #expect(made.viewModel.asksForPassword == false, "Go to Team instead")
        #expect(made.viewModel.generalError == nil, "The message says it once")
        #expect(made.signingOut.signOutCount == 0)
    }

    @Test func aCaseThatChangedIsSaidAndShown() async {
        let sentence = "Your clinic changed while you were deleting your account. Check what goes, then try again."
        let made = make(deleteResult: .failure(AppError.refusal(sentence)))
        await made.viewModel.load()
        made.viewModel.password = "smiledental"
        made.repository.previewResult = .success(Self.soloClinic)
        await made.viewModel.delete()
        #expect(made.viewModel.generalError == sentence)
        #expect(made.viewModel.contentsLine != nil, "Now the clinic's case, with what goes")
    }

    @Test func aSecondTapWhileDeletingDoesNothing() async {
        let made = make()
        await made.viewModel.load()
        made.viewModel.password = "smiledental"
        let viewModel = made.viewModel
        async let first: Void = viewModel.delete()
        async let second: Void = viewModel.delete()
        _ = await (first, second)
        await viewModel.delete()
        #expect(made.repository.passwords.count == 1, "One deletion, and none once the account is gone")
        #expect(made.signingOut.signOutCount == 1)
        #expect(viewModel.canDelete == false)
    }

    // MARK: Loading

    @Test func offlineTheSheetSaysSoAndTriesAgain() async {
        let made = make()
        made.repository.previewResult = .failure(AppError.network)
        await made.viewModel.load()
        #expect(made.viewModel.state == .failed("You're offline. Connect to delete your account."))
        #expect(made.viewModel.asksForPassword == false)
        made.repository.previewResult = .success(AccountDeletionPreview(scope: .member, clinicName: "Smile Dental"))
        await made.viewModel.retry()
        #expect(made.viewModel.asksForPassword)
    }

    @Test func anyOtherLoadFailureSaysToTryAgain() async {
        let made = make()
        made.repository.previewResult = .failure(AppError.unknown("boom"))
        await made.viewModel.load()
        #expect(made.viewModel.state == .failed("Couldn't check what your account holds. Try again."))
    }
}
