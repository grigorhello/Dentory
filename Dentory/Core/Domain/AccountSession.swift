import Foundation

/// Where signing in or signing up lands (MS-110, MS-111): in the clinic, or at admin sign-up's clinic step for an
/// account that has none yet.
nonisolated enum AccountSession: Equatable, Sendable {
    case signedIn(Session)
    case needsClinic(Account)
}
