import Foundation

/// Delete account on the demo clinic for previews and UI tests: Sarah's case is a member's, since Dr. Kim is an admin
/// too; `-demoDeletion onlyAdmin` or `-demoDeletion clinic` shows the other two. An account still at sign-up's clinic
/// step (`lena@newclinic.ca`) is a member of no clinic, as the server answers it. The demo password deletes; any other
/// is wrong.
struct DemoAccountDeletionRepository: AccountDeletionRepository {
    enum Case: String {
        case member, onlyAdmin, clinic

        /// `-demoDeletion onlyAdmin` or `-demoDeletion clinic` on the launch line, else a member.
        static var launched: Case {
            UserDefaults.standard.string(forKey: "demoDeletion").flatMap(Self.init(rawValue:)) ?? .member
        }
    }

    var scope: Case = .member
    /// Read for an account without a clinic: signed up, no session yet.
    var auth: PreviewAuthService?

    func preview() async throws -> AccountDeletionPreview {
        if let auth, auth.session == nil, auth.account != nil {
            return AccountDeletionPreview(scope: .member, clinicName: nil)
        }
        return switch scope {
        case .member:
            AccountDeletionPreview(scope: .member, clinicName: Session.demo.clinicName)
        case .onlyAdmin:
            AccountDeletionPreview(scope: .onlyAdmin, clinicName: Session.demo.clinicName)
        case .clinic:
            AccountDeletionPreview(
                scope: .clinic(.init(products: 29, history: 64, invoices: 1, invitations: 1, hasSubscription: true)),
                clinicName: Session.demo.clinicName
            )
        }
    }

    func deleteAccount(password: String) async throws {
        guard password == PreviewAuthService.demoPassword else { throw AppError.wrongPassword }
    }
}
