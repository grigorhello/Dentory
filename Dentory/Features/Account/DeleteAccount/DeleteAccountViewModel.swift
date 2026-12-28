import Foundation
import Observation

/// Delete account (MS-164; Apple's App Review Guideline 5.1.1(v)), opened from Account by every role: what deleting
/// the account does, which the server decides as the sheet opens, then the current password and the danger Delete
/// account. The only admin of a clinic with other members is refused before the password is asked and sent to Team.
/// A deletion is never queued: offline, the sheet says so and nothing is sent. Read-only mode does not block it. Once
/// deleted, the device is cleared as after Sign out and Sign in shows "Account deleted".
@MainActor
@Observable
final class DeleteAccountViewModel {
    enum LoadState: Equatable {
        case loading
        case loaded(AccountDeletionPreview)
        case failed(String)
    }

    static let title = "Delete account?"
    static let deleteTitle = "Delete account"
    static let keepTitle = "Keep"
    static let goToTeamTitle = "Go to Team"
    static let retryTitle = "Try again"
    static let deletedToast = "Account deleted"
    static let offline = "You're offline. Connect to delete your account."
    static let failed = "Couldn't delete your account. Try again."
    static let loadFailed = "Couldn't check what your account holds. Try again."

    private(set) var state: LoadState = .loading
    var password = "" {
        didSet { if password != oldValue { passwordError = nil } }
    }
    var isPasswordShown = false
    /// "Wrong password.", under the field.
    private(set) var passwordError: String?
    /// Offline, a refusal or a failure, above the buttons.
    private(set) var generalError: String?
    /// The account is gone: nothing more is sent while the device is cleared and the sheet leaves with Account.
    private(set) var isDeleted = false

    private let repository: AccountDeletionRepository
    private let networkMonitor: NetworkMonitoring
    private let signingOut: SigningOut
    /// Shows the toast that greets the next screen, Sign in.
    private let announce: @MainActor (String) -> Void
    private let submitGuard = SubmitGuard()

    init(
        repository: AccountDeletionRepository, networkMonitor: NetworkMonitoring, signingOut: SigningOut,
        announce: @escaping @MainActor (String) -> Void
    ) {
        self.repository = repository
        self.networkMonitor = networkMonitor
        self.signingOut = signingOut
        self.announce = announce
    }

    func load() async {
        do {
            state = .loaded(try await repository.preview())
        } catch {
            state = .failed(AppError(error) == .network ? Self.offline : Self.loadFailed)
        }
    }

    func retry() async {
        state = .loading
        await load()
    }

    var preview: AccountDeletionPreview? {
        if case .loaded(let preview) = state { return preview }
        return nil
    }

    /// The password and the danger button show for a member and for the clinic's only member, never for the only admin.
    var asksForPassword: Bool {
        guard let preview else { return false }
        return preview.scope != .onlyAdmin
    }

    var isDeleting: Bool { submitGuard.isBusy }

    /// Disabled until a password is typed (PRD §7).
    var canDelete: Bool {
        asksForPassword && !password.isEmpty && !isDeleting && !isDeleted
    }

    /// Delete account: the password is checked by the server, then the account goes, with the clinic when it is the
    /// only member's. Nothing is sent offline; a wrong password shows under the field and deletes nothing.
    func delete() async {
        guard canDelete else { return }
        await submitGuard.run {
            generalError = nil
            passwordError = nil
            guard networkMonitor.isConnected else {
                generalError = Self.offline
                return
            }
            do {
                try await repository.deleteAccount(password: password)
            } catch {
                await show(AppError(error))
                return
            }
            isDeleted = true
            await signingOut.signOut()
            announce(Self.deletedToast)
        }
    }

    /// A wrong password under the field; the server's sentence when the case changed meanwhile, with the sheet brought
    /// up to date (the only admin is then sent to Team); offline as offline; anything else as a failed deletion.
    private func show(_ error: AppError) async {
        switch error {
        case .validation(let field, let message) where field == "password":
            passwordError = message
        case .validation(_, let message):
            generalError = message
            await load()
            if preview?.scope == .onlyAdmin { generalError = nil }
        case .network:
            generalError = Self.offline
        case .notFound, .forbidden, .readOnly, .unknown:
            generalError = Self.failed
        }
    }
}
