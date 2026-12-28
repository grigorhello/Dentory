import Foundation

/// What deleting the signed-in account does (MS-164), as the server decides it when Delete account opens
/// (`account_deletion_preview`): the clinic keeps going, the only admin is refused, or the clinic goes too.
nonisolated struct AccountDeletionPreview: Equatable, Sendable {
    enum Scope: Equatable, Sendable {
        /// Staff, or an admin while another admin remains, or an account without a clinic: the clinic, its stock and
        /// its history stay, and what they recorded reads "Former teammate".
        case member
        /// The only admin while other members remain: refused until another teammate is an admin.
        case onlyAdmin
        /// The clinic's only member (pending invitations do not count): the clinic goes with the account.
        case clinic(ClinicContents)
    }

    /// What goes with the clinic, as the clinic sees it: products not deleted, history rows, invoices not discarded,
    /// invitations still open, and whether a paid plan is cancelled.
    struct ClinicContents: Equatable, Sendable {
        var products = 0
        var history = 0
        var invoices = 0
        var invitations = 0
        var hasSubscription = false
    }

    let scope: Scope
    /// Nil for an account without a clinic.
    let clinicName: String?
}
