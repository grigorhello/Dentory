import SwiftUI

/// The sentence for the case, what goes with a clinic, the password, and what went wrong.
struct DeleteAccountContent: View {
    @Bindable var viewModel: DeleteAccountViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            switch viewModel.state {
            case .loading:
                SkeletonRow(showsDivider: false)
            case .failed(let message):
                Notice(message, tone: .danger, identifier: "deleteAccount.error")
            case .loaded:
                explanation
                if viewModel.asksForPassword {
                    passwordField
                }
                if let error = viewModel.generalError {
                    Notice(error, tone: .danger, identifier: "deleteAccount.error")
                }
            }
        }
    }

    @ViewBuilder private var explanation: some View {
        if let message = viewModel.message {
            Text(message)
                .textStyle(.body16)
                .foregroundStyle(Color.ms.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("deleteAccount.message")
        }
        if let contents = viewModel.contentsLine {
            Text(contents)
                .textStyle(.bodyStrong14)
                .foregroundStyle(Color.ms.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("deleteAccount.contents")
        }
        if let subscription = viewModel.subscriptionLine {
            Text(subscription)
                .textStyle(.body14)
                .foregroundStyle(Color.ms.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var passwordField: some View {
        MSTextField(
            "Password",
            text: $viewModel.password,
            identifier: "deleteAccount.password",
            placeholder: "Your current password",
            error: viewModel.passwordError,
            trailingIcon: viewModel.isPasswordShown ? .eyeOff : .eye,
            trailingAction: .init(
                label: viewModel.isPasswordShown ? "Hide password" : "Show password",
                identifier: "deleteAccount.password.toggle"
            ) { viewModel.isPasswordShown.toggle() },
            isSecure: !viewModel.isPasswordShown,
            contentType: .password
        )
        .submitLabel(.done)
    }
}
