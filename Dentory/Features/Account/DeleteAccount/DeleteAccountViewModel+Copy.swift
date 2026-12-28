import Foundation

/// Delete account's sentences for each case (decisions log, 2026-12-28): what goes, what stays, and that it cannot be
/// undone, in the one sentence a destructive sheet starts with (PRD §7).
extension DeleteAccountViewModel {
    /// The name the clinic's history gives a deleted account, wherever it named the person (MS-164).
    static let formerTeammate = PersonName.formerTeammate

    /// What happens, for the case the server decided; nil while it loads.
    var message: String? {
        guard let preview else { return nil }
        let clinic = preview.clinicName ?? "your clinic"
        switch preview.scope {
        case .member where preview.clinicName == nil:
            return "Your login, name and email are deleted. This can't be undone."
        case .member:
            return "Your login, name and email are deleted. \(clinic) keeps its stock and history, and what you "
                + "recorded stays under \"\(Self.formerTeammate)\". This can't be undone."
        case .onlyAdmin:
            return "You're the only admin of \(clinic). Make another teammate an admin in Team first, then delete "
                + "your account."
        case .clinic:
            return "You're the only member of \(clinic), so the clinic is deleted with your account: its products, "
                + "history, invoices and their files, logo, exports, To buy, alerts and invitations. "
                + "This can't be undone."
        }
    }

    /// "29 products · 64 history entries · 1 invoice · 1 invitation": what goes with the clinic, zeros left out.
    var contentsLine: String? {
        guard case .clinic(let contents)? = preview?.scope else { return nil }
        let line = Caption.joined(
            Self.count(contents.products, "product", "products"),
            Self.count(contents.history, "history entry", "history entries"),
            Self.count(contents.invoices, "invoice", "invoices"),
            Self.count(contents.invitations, "invitation", "invitations")
        )
        return line.isEmpty ? nil : line
    }

    /// A clinic on a paid plan: the plan stops with the clinic.
    var subscriptionLine: String? {
        guard case .clinic(let contents)? = preview?.scope, contents.hasSubscription else { return nil }
        return "The clinic's subscription is cancelled now. Stripe keeps its billing invoices."
    }

    private static func count(_ count: Int, _ one: String, _ many: String) -> String? {
        switch count {
        case 0: nil
        case 1: "1 \(one)"
        default: "\(count) \(many)"
        }
    }
}
