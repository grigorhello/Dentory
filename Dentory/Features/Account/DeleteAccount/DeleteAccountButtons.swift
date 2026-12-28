import SwiftUI

/// Delete account and Keep; Go to Team and Keep for the only admin; Try again and Keep when the case could not load.
struct DeleteAccountButtons: View {
    let viewModel: DeleteAccountViewModel
    let onKeep: () -> Void
    let onGoToTeam: () -> Void

    var body: some View {
        VStack(spacing: Spacing.sm) {
            switch viewModel.state {
            case .loading:
                EmptyView()
            case .failed:
                MSButton(DeleteAccountViewModel.retryTitle, variant: .tertiary, isFullWidth: true, action: retry)
                    .accessibilityIdentifier("deleteAccount.retry")
            case .loaded where viewModel.asksForPassword:
                MSButton(
                    DeleteAccountViewModel.deleteTitle, variant: .danger, isFullWidth: true,
                    isLoading: viewModel.isDeleting, isDisabled: !viewModel.canDelete, action: delete
                )
                .accessibilityIdentifier("deleteAccount.confirm")
            case .loaded:
                MSButton(DeleteAccountViewModel.goToTeamTitle, icon: .users, isFullWidth: true, action: onGoToTeam)
                    .accessibilityIdentifier("deleteAccount.goToTeam")
            }
            MSButton(
                DeleteAccountViewModel.keepTitle, variant: .text, isFullWidth: true, isDisabled: viewModel.isDeleting,
                action: onKeep
            )
            .accessibilityIdentifier("deleteAccount.cancel")
        }
    }

    private func retry() {
        Task { await viewModel.retry() }
    }

    private func delete() {
        Task { await viewModel.delete() }
    }
}
