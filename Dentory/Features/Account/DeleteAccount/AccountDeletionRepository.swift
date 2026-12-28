import Foundation

/// Account › Delete account (MS-164): what deleting the signed-in account does, then the deletion itself. Neither is
/// queued offline.
protocol AccountDeletionRepository: Sendable {
    /// The signed-in member's case, decided by the server now.
    func preview() async throws -> AccountDeletionPreview

    /// Deletes the account after checking `password`, the clinic with it when the preview said so. Throws
    /// `AppError.validation(field: "password", …)` for a wrong password or too many tries, a refusal with the
    /// server's sentence when the case changed (the only admin, a teammate who joined or left), `AppError.network`
    /// offline.
    func deleteAccount(password: String) async throws
}
