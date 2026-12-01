import NexusKit
import SwiftUI

/// A9 Delete account (docs/design/ios-account.md 2.10, Guideline 5.1.1(v)). Step 1 — what is deleted and what stays;
/// step 2 — password (+ 2FA code) and deletion right away. Pairings with PCs and the device key are not touched.
/// Apple-only accounts: re-sign-in with Apple is not available yet (owner decision 2026-11-30) — a notice instead.
struct DeleteAccountView: View {
    @Bindable var model: AccountModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    /// Gives the PC controller for the Help & Support link (Apple-only notice).
    @Environment(\.pairingContext) private var pairing

    /// Subscription warning (`account.delete.sub.*`): off until E7.
    static let showsSubscriptionBlock = false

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
                    }
                }
                .padding(Theme.Space.xl)
            }
        }
        .navigationTitle(Text("account.delete.row"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.beginDelete() }
        .onDisappear { if !model.accountDeleted { model.cancelDelete() } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { model.deleteWentToBackground() }
        }
        .onChange(of: model.accountDeleted) { _, deleted in
            if deleted { dismiss() }
        }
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
        if Self.showsSubscriptionBlock {
            // E7: App Store / website subscription warning and "Manage Subscriptions".
            WarningBlock("account.delete.sub.appstore")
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
            // TEMP until Apple re-sign-in: no password field, no Apple button.
            WarningBlock("account.delete.apple.unavailable")
            if let controller = pairing?.controller {
                NavigationLink {
                    HelpView(controller: controller)
                } label: {
                    NavRow(title: "more.help", systemImage: "questionmark.circle")
                }
                .buttonStyle(PressableButtonStyle())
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

    // MARK: Parts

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
