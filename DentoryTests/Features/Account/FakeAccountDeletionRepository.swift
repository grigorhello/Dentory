import Foundation
@testable import Dentory

/// Answers a canned preview and deletion, recording the passwords it was sent, as `delete_account` refuses.
final class FakeAccountDeletionRepository: AccountDeletionRepository, @unchecked Sendable {
    var previewResult: Result<AccountDeletionPreview, Error>
    var deleteResult: Result<Void, Error>
    /// Runs inside `deleteAccount`, so a test can see what had happened by then.
    var onDelete: (() -> Void)?
    private(set) var previewCount = 0
    private(set) var passwords: [String] = []

    init(
        preview: AccountDeletionPreview = AccountDeletionPreview(scope: .member, clinicName: "Smile Dental"),
        deleteResult: Result<Void, Error> = .success(())
    ) {
        previewResult = .success(preview)
        self.deleteResult = deleteResult
    }

    func preview() async throws -> AccountDeletionPreview {
        previewCount += 1
        return try previewResult.get()
    }

    func deleteAccount(password: String) async throws {
        passwords.append(password)
        onDelete?()
        try deleteResult.get()
    }
}
