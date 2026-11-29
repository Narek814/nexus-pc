import NexusKit
import SwiftUI

/// A3 Reset password (docs/design/ios-account.md 2.4). Step 1 always gives the same answer, whether or
/// not the account exists. Step 2 needs the token from the email link; link handling comes with the
/// real client (E6-ACC-1b), so in this build step 2 is reached only from previews.
struct ResetPasswordView: View {
    @Bindable var model: AccountModel

    init(model: AccountModel) {
        self.model = model
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    Text("account.reset.title")
                        .font(Theme.Typography.title)
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .lineLimit(nil)
                        .accessibilityAddTraits(.isHeader)
                    if model.resetToken != nil {
                        newPasswordStep
                    } else {
                        requestStep
                    }
                }
                .padding(Theme.Space.xl)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var requestStep: some View {
        if model.resetSent {
            GlassCard {
                Label {
                    Text("account.reset.sent")
                        .font(Theme.Typography.body)
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "envelope.fill")
                        .foregroundStyle(Theme.Palette.accentSecondary)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityElement(children: .combine)
            .onAppear {
                AccessibilityNotification.Announcement(String(localized: "account.reset.sent")).post()
            }
        } else {
            FormField("account.email", text: $model.resetEmail, kind: .email)
                .disabled(model.isResetting)
            if let error = model.resetError {
                ErrorCard(message: String(localized: error))
            }
            NeonButton(title: "account.reset.send", systemImage: "paperplane", isLoading: model.isResetting) {
                Task { await model.requestReset() }
            }
            .disabled(!AccountForms.isFilled(model.resetEmail) || model.isRateLimited)
        }
    }

    @ViewBuilder
    private var newPasswordStep: some View {
        if model.resetExpired {
            ErrorCard(message: String(localized: "account.reset.expired"))
            SecondaryButton(title: "account.reset.send", systemImage: "paperplane") {
                model.restartReset()
            }
        } else {
            Group {
                FormField("account.password.new", text: $model.newPassword, kind: .password(isNew: true),
                          hint: "account.password.hint", error: model.newPasswordError)
                FormField("account.password.repeat", text: $model.repeatPassword, kind: .password(isNew: true),
                          error: model.repeatPasswordError)
            }
            .disabled(model.isResetting)
            if let error = model.resetError {
                ErrorCard(message: String(localized: error))
            }
            NeonButton(title: "account.reset.save", systemImage: "checkmark", isLoading: model.isResetting) {
                Task { await model.saveNewPassword() }
            }
            .disabled(!AccountForms.isFilled(model.newPassword, model.repeatPassword) || model.isRateLimited)
        }
    }
}

#if DEBUG
#Preview("A3 · step 1") { NavigationStack { ResetPasswordView(model: .debug()) } }
#Preview("A3 · step 2 · AX5") {
    let model = AccountModel.debug()
    model.resetToken = "preview"
    return NavigationStack { ResetPasswordView(model: model) }.environment(\.dynamicTypeSize, .accessibility5)
}
#Preview("A3 · link expired") {
    let model = AccountModel.debug()
    model.resetToken = FakeAccountService.expiredResetToken
    return NavigationStack { ResetPasswordView(model: model) }
}
#endif
