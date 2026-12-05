import NexusKit
import SwiftUI

/// A6 Security (docs/design/ios-account.md 2.7): change password, two-step verification on/off,
/// "Sign Out Everywhere" (PCs stay linked). Apple-only accounts have no password and no 2FA row.
struct SecurityView: View {
    @Bindable var model: AccountModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmsSignOutAll = false
    @State private var confirmsDisable = false
    @State private var isDisabling = false

    init(model: AccountModel) {
        self.model = model
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    if let error = model.securityError, !isDisabling {
                        ErrorCard(message: String(localized: error))
                    }
                    if model.isProviderUser {
                        Text(model.isGoogleUser ? "account.security.googleOnly" : "account.security.appleOnly")
                            .font(Theme.Typography.callout)
                            .foregroundStyle(Theme.Palette.textSecondary)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        NavigationLink {
                            ChangePasswordView(model: model)
                        } label: {
                            NavRow(title: "account.security.password", systemImage: "key")
                        }
                        .buttonStyle(PressableButtonStyle())
                        totpRow
                        if isDisabling { disableForm }
                    }
                    Button(role: .destructive) {
                        confirmsSignOutAll = true
                    } label: {
                        HStack(spacing: Theme.Space.s) {
                            if model.isSecurityBusy && !isDisabling {
                                ProgressView().tint(Theme.Palette.stateDanger)
                            }
                            Text("account.security.signOutAll")
                                .font(Theme.Typography.headline)
                                .lineLimit(nil)
                                .multilineTextAlignment(.leading)
                        }
                        .foregroundStyle(Theme.Palette.stateDanger)
                        .frame(maxWidth: .infinity, minHeight: Theme.Size.hit, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(model.isSecurityBusy)
                    .padding(.top, Theme.Space.l)
                    Text("account.security.signOutAll.confirm")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Theme.Space.xl)
            }
        }
        .navigationTitle(Text("account.security.row"))
        .navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .top) { AccountToastHost(model: model) }
        .confirmationDialog(Text("account.security.signOutAll.confirm"), isPresented: $confirmsSignOutAll,
                            titleVisibility: .visible) {
            Button("account.security.signOutAll", role: .destructive) {
                Task { await model.signOutEverywhere() }
            }
            Button("common.cancel", role: .cancel) {}
        }
        .confirmationDialog(Text("account.totp.disable.confirm"), isPresented: $confirmsDisable,
                            titleVisibility: .visible) {
            Button("account.totp.disable.action", role: .destructive) {
                model.prepareDisableTotp()
                isDisabling = true
            }
            Button("common.cancel", role: .cancel) {}
        }
        .onChange(of: model.snapshot == nil) { _, signedOut in
            if signedOut { dismiss() }
        }
    }

    @ViewBuilder
    private var totpRow: some View {
        let isOn = model.snapshot?.totpEnabled ?? false
        if isOn {
            Button {
                confirmsDisable = true
            } label: {
                totpLabel(isOn: true)
            }
            .buttonStyle(PressableButtonStyle())
            .disabled(isDisabling)
        } else {
            NavigationLink {
                TotpSetupView(model: model)
            } label: {
                totpLabel(isOn: false)
            }
            .buttonStyle(PressableButtonStyle())
        }
    }

    private func totpLabel(isOn: Bool) -> some View {
        GlassCard {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Space.m) { totpTexts(isOn: isOn) }
                VStack(alignment: .leading, spacing: Theme.Space.xs) { totpTexts(isOn: isOn) }
            }
            .frame(minHeight: Theme.Size.hit)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func totpTexts(isOn: Bool) -> some View {
        Text("account.security.totp")
            .font(Theme.Typography.body)
            .foregroundStyle(Theme.Palette.textPrimary)
            .lineLimit(nil)
        Spacer(minLength: Theme.Space.s)
        (isOn ? Text("account.security.totp.on") : Text("account.security.totp.off"))
            .font(Theme.Typography.callout)
            .foregroundStyle(isOn ? Theme.Palette.stateSuccess : Theme.Palette.textSecondary)
    }

    /// Turning 2FA off needs the current code.
    private var disableForm: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            CodeField("account.totp.title", code: $model.securityCode, error: model.securityCodeError,
                      isLoading: model.isSecurityBusy)
                .disabled(model.isSecurityBusy)
            if let error = model.securityError {
                ErrorCard(message: String(localized: error))
            }
            NeonButton(title: "account.totp.disable.action", systemImage: "lock.open", role: .destructive,
                       isLoading: model.isSecurityBusy) {
                Task {
                    if await model.disableTotp() { isDisabling = false }
                }
            }
            .disabled(AccountForms.normalizeTotp(model.securityCode) == nil)
            SecondaryButton(title: "common.cancel") {
                model.prepareDisableTotp()
                isDisabling = false
            }
        }
    }
}

/// A6 → Change Password: current + new ×2.
struct ChangePasswordView: View {
    @Bindable var model: AccountModel
    @Environment(\.dismiss) private var dismiss

    init(model: AccountModel) {
        self.model = model
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    Group {
                        FormField("account.security.password.current", text: $model.currentPassword,
                                  kind: .password(isNew: false), error: model.currentPasswordError)
                        FormField("account.password.new", text: $model.changedPassword, kind: .password(isNew: true),
                                  hint: "account.password.hint", error: model.changedPasswordError)
                        FormField("account.password.repeat", text: $model.changedPasswordRepeat,
                                  kind: .password(isNew: true), error: model.changedRepeatError)
                    }
                    .disabled(model.isChangingPassword)
                    if let error = model.changePasswordError {
                        ErrorCard(message: String(localized: error))
                    }
                    NeonButton(title: "account.reset.save", systemImage: "checkmark", isLoading: model.isChangingPassword) {
                        Task { await model.changePassword() }
                    }
                    .disabled(!model.canChangePassword || model.isRateLimited)
                }
                .padding(Theme.Space.xl)
            }
        }
        .navigationTitle(Text("account.security.password"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.beginChangePassword() }
        .onChange(of: model.passwordChanged) { _, changed in
            if changed { dismiss() }
        }
    }
}

#if DEBUG
private struct SecurityPreview: View {
    @State private var model: AccountModel

    init(method: SignInMethod, totp: Bool) {
        _model = State(initialValue: .debug(signedIn: AccountSnapshot(
            email: FakeAccountService.sampleEmail, signInMethod: method, plan: .free,
            totpEnabled: totp, fetchedAt: Date())))
    }

    var body: some View {
        NavigationStack { SecurityView(model: model) }
            .task { await model.refresh() }
    }
}

#Preview("A6 · password user") { SecurityPreview(method: .password, totp: true) }
#Preview("A6 · Apple · AX5") {
    SecurityPreview(method: .apple, totp: false).environment(\.dynamicTypeSize, .accessibility5)
}
#endif
