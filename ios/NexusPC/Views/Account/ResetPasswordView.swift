import NexusKit
import SwiftUI

/// A3 Reset password (docs/design/ios-account.md 2.4). Step 1 always gives the same answer, whether or
/// not the account exists. Step 2 needs the token from the email link; link handling comes with the
/// real client (E6-ACC-1b), so in this build step 2 is reached only from previews.
struct ResetPasswordView: View {
    @Bindable var model: AccountModel
    @State private var showsLostHelp = false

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
            if model.resetNeedsTotp {
                totpStep
            }
            if let error = model.resetError {
                ErrorCard(message: String(localized: error))
            }
            NeonButton(title: model.resetNeedsTotp ? "account.reset.totp.save" : "account.reset.save",
                       systemImage: "checkmark", isLoading: model.isResetting) {
                Task { await model.saveNewPassword() }
            }
            .disabled(!AccountForms.isFilled(model.newPassword, model.repeatPassword) || model.isRateLimited
                      || (model.resetNeedsTotp && AccountForms.normalizeTotp(model.resetTotpCode) == nil))
        }
    }

    /// Two-step verification is on (M2): the same code field and filter as A4.
    /// Texts account.reset.totp.*: docs/design/ios-account.md (A3, step 2, 2FA).
    @ViewBuilder
    private var totpStep: some View {
        Text("account.reset.totp.title")
            .font(Theme.Typography.headline)
            .foregroundStyle(Theme.Palette.textPrimary)
            .lineLimit(nil)
            .accessibilityAddTraits(.isHeader)
        Text("account.reset.totp.body")
            .font(Theme.Typography.body)
            .foregroundStyle(Theme.Palette.textSecondary)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
        CodeField("account.reset.totp.title", code: $model.resetTotpCode, error: model.resetTotpError,
                  isLoading: model.isResetting)
            .disabled(model.isResetting || model.isRateLimited)
            .onChange(of: model.resetTotpCode) { _, _ in model.resetTotpChanged() }
        // Support is the only way to reset 2FA; without a configured support link the row is hidden (as in A4).
        if let support = AccountLinks.support {
            Button {
                showsLostHelp.toggle()
            } label: {
                Text("account.totp.lost")
                    .font(Theme.Typography.callout.weight(.semibold))
                    .foregroundStyle(Theme.Palette.accentPrimary)
                    .lineLimit(nil)
                    .frame(minHeight: Theme.Size.hit, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showsLostHelp {
                Link(destination: support) {
                    Text("account.totp.lostBody \(support.absoluteString)")
                        .font(Theme.Typography.callout)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: Theme.Size.hit, alignment: .leading)
                }
            }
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
