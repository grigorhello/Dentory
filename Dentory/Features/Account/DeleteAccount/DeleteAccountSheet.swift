import SwiftUI

/// "Delete account?" (MS-164), from Account's last row: what goes and what stays for the case the server decided, the
/// current password and the danger Delete account with Keep (PRD §7 destructive); for the only admin, why not and Go
/// to Team. The sheet owns its view model and stays open while the account is being deleted.
struct DeleteAccountSheet: View {
    @State private var viewModel: DeleteAccountViewModel
    let onKeep: () -> Void
    let onGoToTeam: () -> Void

    init(viewModel: DeleteAccountViewModel, onKeep: @escaping () -> Void, onGoToTeam: @escaping () -> Void) {
        _viewModel = State(initialValue: viewModel)
        self.onKeep = onKeep
        self.onGoToTeam = onGoToTeam
    }

    var body: some View {
        MSSheet(DeleteAccountViewModel.title, identifier: "deleteAccount") {
            DeleteAccountContent(viewModel: viewModel)
        } primary: {
            DeleteAccountButtons(viewModel: viewModel, onKeep: onKeep, onGoToTeam: onGoToTeam)
        }
        .sheetCloseDisabled(viewModel.isDeleting)
        .task { await viewModel.load() }
    }
}

#Preview("Delete account? · Member") {
    @Previewable @State var isPresented = true
    Color.ms.canvas
        .msSheet(isPresented: $isPresented) {
            DeleteAccountSheet(
                viewModel: AppDependencies.preview().makeDeleteAccountViewModel(
                    sessionStore: SessionStore(auth: PreviewAuthService(session: .demo))
                ),
                onKeep: { isPresented = false }, onGoToTeam: { isPresented = false }
            )
        }
}
