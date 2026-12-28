import Foundation

/// Delete account on the demo clinic for previews and UI tests: Sarah's case is a member's, since Dr. Kim is an admin
/// too; `-demoDeletion onlyAdmin` or `-demoDeletion clinic` shows the other two. The demo password deletes; any other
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

    func preview() async throws -> AccountDeletionPreview {
        switch scope {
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
