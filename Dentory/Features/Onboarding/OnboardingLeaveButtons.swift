import SwiftUI

/// Step 2's ways out, at the end of its scroll content under City and Country (decisions log, 2026-12-28): Sign out, and
/// Delete account in the danger color of Account's Delete account row, so an account that never made its clinic can
/// leave or be deleted without creating one (Guideline 5.1.1(v)). Out of the pinned bar, which rides on the keyboard
/// and would otherwise grow over City and Country while Clinic name is typed.
struct OnboardingLeaveButtons: View {
    let viewModel: OnboardingViewModel

    var body: some View {
        VStack(spacing: Spacing.xs) {
            MSButton("Sign out", variant: .text, isFullWidth: true, isLoading: viewModel.isSigningOut, action: signOut)
                .accessibilityIdentifier("onboard.signOut")
            Button(action: viewModel.askToDeleteAccount) {
                Text("Delete account")
                    .foregroundStyle(Color.ms.danger)
            }
            .buttonStyle(.ms(.text, fullWidth: true))
            .accessibilityIdentifier("onboard.deleteAccount")
        }
    }

    private func signOut() {
        Task { await viewModel.signOut() }
    }
}
