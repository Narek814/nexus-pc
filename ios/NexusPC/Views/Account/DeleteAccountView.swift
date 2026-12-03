import AuthenticationServices
import NexusKit
import StoreKit
import SwiftUI

/// A9 Delete account (docs/design/ios-account.md 2.10, Guideline 5.1.1(v)). Step 1 — what is deleted and what stays;
/// step 2 — password (+ 2FA code), or Sign in with Apple for Apple accounts (E7-5), and deletion right away.
/// Pairings with PCs and the device key are not touched. `.done` — notices after deletion, when there are any.
struct DeleteAccountView: View {
    @Bindable var model: AccountModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    init(model: AccountModel) {
        self.model = model
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    switch model.deleteStep {
                    case .overview: overview
                    case .reauth: reauth
                    case .done: done
                    }
                }
                .padding(Theme.Space.xl)
            }
        }
        .navigationTitle(Text("account.delete.row"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.beginDelete() }
        .onDisappear {
            if model.deleteStep == .done {
                model.acknowledgeDeletion()
            } else if !model.accountDeleted {
                model.cancelDelete()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { model.deleteWentToBackground() }
        }
        .onChange(of: model.accountDeleted) { _, deleted in
            if deleted && !model.deleteHasNotices { dismiss() }
        }
        .manageSubscriptionsSheet(isPresented: $model.isManageSubscriptionsPresented)
    }

    // MARK: Step 1

    @ViewBuilder
    private var overview: some View {
        Text("account.delete.title")
            .font(Theme.Typography.title)
            .foregroundStyle(Theme.Palette.textPrimary)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            paragraph("account.delete.list.heading")
            bullet("account.delete.list.account")
            bullet("account.delete.list.pcs")
            bullet("account.delete.list.pro")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("account.delete.list"))
        paragraph("account.delete.keeps")
        if model.deleteShowsSubscriptionWarning {
            subscriptionBlock
        }
        NeonButton(title: "account.delete.continue", systemImage: "arrow.right", role: .destructive) {
            model.continueDelete()
        }
        .padding(.top, Theme.Space.m)
        cancelButton
    }

    // MARK: Step 2

    @ViewBuilder
    private var reauth: some View {
        if model.isAppleUser {
            Text("account.delete.reauth.title")
                .font(Theme.Typography.title)
                .foregroundStyle(Theme.Palette.textPrimary)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            paragraph("account.delete.apple.body")
            if let error = model.deleteError {
                ErrorCard(message: String(localized: error))
            }
            if model.deleteShowsTotp {
                // Entered before the Apple sheet: the one-time Apple code is then used right away.
                CodeField("account.totp.title", code: $model.deleteTotpCode, error: model.deleteTotpError,
                          isLoading: model.isDeleting)
                    .disabled(model.isDeleting)
                    .onChange(of: model.deleteTotpCode) { _, _ in model.deleteTotpChanged() }
            }
            SignInWithAppleButton(.continue) { request in
                model.prepareAppleDeleteRequest(request)
            } onCompletion: { result in
                Task { await model.completeAppleDelete(result) }
            }
            .signInWithAppleButtonStyle(.white)
            .frame(maxWidth: .infinity, minHeight: Theme.Size.hit)
            .frame(height: 50)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .disabled(!model.canStartAppleDelete)
            .opacity(model.canStartAppleDelete ? 1 : Theme.Size.disabledOpacity)
            .accessibilityLabel(Text("account.delete.apple.button"))
            .padding(.top, Theme.Space.m)
            if model.isDeleting {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(Text("common.inProgress"))
            }
            cancelButton
        } else if model.isGoogleUser {
            Text("account.delete.reauth.title")
                .font(Theme.Typography.title)
                .foregroundStyle(Theme.Palette.textPrimary)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            paragraph("account.delete.google.body")
            if let error = model.deleteError {
                ErrorCard(message: String(localized: error))
            }
            if model.deleteShowsTotp {
                // Entered before the web sheet: the fresh Google sign-in is then used for deletion right away.
                CodeField("account.totp.title", code: $model.deleteTotpCode, error: model.deleteTotpError,
                          isLoading: model.isDeleting)
                    .disabled(model.isDeleting)
                    .onChange(of: model.deleteTotpCode) { _, _ in model.deleteTotpChanged() }
            }
            GoogleSignInButton(title: "account.google.continue") {
                guard let url = model.beginGoogleDelete() else { return }
                Task {
                    let result = await GoogleSignInButton.authenticate(webAuthenticationSession, url: url)
                    await model.completeGoogleDelete(result)
                }
            }
            .disabled(!model.canStartGoogleDelete)
            .opacity(model.canStartGoogleDelete ? 1 : Theme.Size.disabledOpacity)
            .accessibilityLabel(Text("account.delete.google.button"))
            .padding(.top, Theme.Space.m)
            if model.isDeleting {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(Text("common.inProgress"))
            }
            cancelButton
        } else {
            Text("account.delete.reauth.title")
                .font(Theme.Typography.title)
                .foregroundStyle(Theme.Palette.textPrimary)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            paragraph("account.delete.reauth.body")
            if let error = model.deleteError {
                if model.deleteCanRetry || model.isDeleteOffline {
                    ErrorCard(message: String(localized: error), isRetrying: model.isDeleting) {
                        Task { await model.retryDelete() }
                    }
                } else {
                    ErrorCard(message: String(localized: error))
                }
            }
            FormField("account.password", text: $model.deletePassword, kind: .password(isNew: false)) {
                Task { await model.deleteAccount() }
            }
            .disabled(model.isDeleting)
            if model.deleteShowsTotp {
                CodeField("account.totp.title", code: $model.deleteTotpCode, error: model.deleteTotpError,
                          isLoading: model.isDeleting)
                    .disabled(model.isDeleting)
                    .onChange(of: model.deleteTotpCode) { _, _ in model.deleteTotpChanged() }
            }
            NeonButton(title: "account.delete.button", systemImage: "trash", role: .destructive,
                       isLoading: model.isDeleting) {
                Task { await model.deleteAccount() }
            }
            .disabled(!model.canDelete)
            .padding(.top, Theme.Space.m)
            cancelButton
        }
    }

    // MARK: Done (notices after deletion)

    @ViewBuilder
    private var done: some View {
        Text("account.delete.done")
            .font(Theme.Typography.title)
            .foregroundStyle(Theme.Palette.textPrimary)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
        if model.deleteResult?.appleRevokeFailed == true {
            WarningBlock("account.delete.apple.revokeFailed")
        }
        if model.deleteResult?.subscriptionActive == true {
            subscriptionBlock
        }
        NeonButton(title: "common.done", systemImage: "checkmark") {
            dismiss() // onDisappear → acknowledgeDeletion()
        }
        .padding(.top, Theme.Space.m)
    }

    // MARK: Parts

    /// Deleting the account does not cancel an App Store subscription: warning and the Apple sheet.
    @ViewBuilder
    private var subscriptionBlock: some View {
        WarningBlock("account.delete.sub.appstore")
        Button {
            model.isManageSubscriptionsPresented = true
        } label: {
            Text("account.delete.sub.manage")
                .font(Theme.Typography.headline)
                .foregroundStyle(Theme.Palette.accentPrimary)
                .lineLimit(nil)
                .frame(maxWidth: .infinity, minHeight: Theme.Size.hit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var cancelButton: some View {
        Button {
            model.cancelDelete()
            dismiss()
        } label: {
            Text("common.cancel")
                .font(Theme.Typography.headline)
                .foregroundStyle(Theme.Palette.accentPrimary)
                .lineLimit(nil)
                .frame(maxWidth: .infinity, minHeight: Theme.Size.hit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.isDeleting)
    }

    private func paragraph(_ key: LocalizedStringResource) -> some View {
        Text(key)
            .font(Theme.Typography.body)
            .foregroundStyle(Theme.Palette.textPrimary)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func bullet(_ key: LocalizedStringResource) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
            Text(verbatim: "•")
                .font(Theme.Typography.body)
                .foregroundStyle(Theme.Palette.textSecondary)
            Text(key)
                .font(Theme.Typography.body)
                .foregroundStyle(Theme.Palette.textPrimary)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

#if DEBUG
#Preview("A9 · email · AX5") {
    NavigationStack {
        DeleteAccountView(model: .debug(.deleteNeedsTotp, signedIn: AccountSnapshot(
            email: FakeAccountService.sampleEmail, signInMethod: .password, plan: .free,
            totpEnabled: false, fetchedAt: Date())))
    }
    .environment(\.dynamicTypeSize, .accessibility5)
}
#Preview("A9 · Apple") {
    NavigationStack {
        DeleteAccountView(model: .debug(signedIn: AccountSnapshot(
            email: FakeAccountService.sampleEmail, signInMethod: .apple, plan: .free,
            totpEnabled: false, fetchedAt: Date())))
    }
}
#endif
