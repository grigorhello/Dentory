import Foundation
import Supabase

/// `account_deletion_preview` for the signed-in member, and the `delete_account` Edge Function, which checks the
/// password, cancels a clinic's subscription and deletes its files when the clinic goes, deletes the data in one
/// transaction and the login last.
struct SupabaseAccountDeletionRepository: AccountDeletionRepository {
    let client: SupabaseClient

    func preview() async throws -> AccountDeletionPreview {
        do {
            let row: AccountDeletionPreviewRow = try await client.rpc("account_deletion_preview").execute().value
            return row.preview
        } catch {
            throw AppError(error)
        }
    }

    func deleteAccount(password: String) async throws {
        do {
            try await client.functions.invoke(
                "delete_account", options: FunctionInvokeOptions(body: ["password": password])
            )
        } catch {
            throw AppError(functionError: error)
        }
    }
}

/// `account_deletion_preview`'s answer, snake_case keys read by the client's decoder.
nonisolated struct AccountDeletionPreviewRow: Decodable, Sendable {
    let scope: String
    let clinicName: String?
    var products: Int?
    var history: Int?
    var invoices: Int?
    var invitations: Int?
    var hasSubscription: Bool?

    var preview: AccountDeletionPreview {
        let scope: AccountDeletionPreview.Scope = switch self.scope {
        case "only_admin": .onlyAdmin
        case "clinic":
            .clinic(AccountDeletionPreview.ClinicContents(
                products: products ?? 0, history: history ?? 0, invoices: invoices ?? 0,
                invitations: invitations ?? 0, hasSubscription: hasSubscription ?? false
            ))
        default: .member
        }
        return AccountDeletionPreview(scope: scope, clinicName: clinicName)
    }
}
