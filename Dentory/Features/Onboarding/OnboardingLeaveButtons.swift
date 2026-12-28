import SwiftUI

/// Step 2's ways out, under Create clinic as step 3 shows Skip for now (decisions log, 2026-12-28): Sign out, and
/// Delete account in the danger color of Account's Delete account row, so an account that never made its clinic can
/// leave or be deleted without creating one (Guideline 5.1.1(v)).
struct OnboardingLeaveButtons: View {
    let viewModel: OnboardingViewModel

    var body: some View {
        MSButton("Sign out", variant: .text, isFullWidth: true, isLoading: viewModel.isSigningOut, action: signOut)
            .accessibilityIdentifier("onboard.signOut")
        Button(action: viewModel.askToDeleteAccount) {
            Text("Delete account")
                .foregroundStyle(Color.ms.danger)
        }
        .buttonStyle(.ms(.text, fullWidth: true))
        .accessibilityIdentifier("onboard.deleteAccount")
    }

    private func signOut() {
        Task { await viewModel.signOut() }
    }
}
