import NexusKit
import SwiftUI

/// A2 Confirm email (docs/design/ios-account.md 2.3). "Send Email Again" waits 60 s with a countdown.
struct VerifyEmailView: View {
    @Bindable var model: AccountModel

    init(model: AccountModel) {
        self.model = model
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    Image(systemName: "envelope.badge")
                        .font(Theme.Typography.display)
                        .foregroundStyle(Theme.Palette.accentGradient)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                    Text("account.verify.title")
                        .font(Theme.Typography.title)
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .lineLimit(nil)
                        .accessibilityAddTraits(.isHeader)
                    Text("account.verify.body \(model.pendingEmail)")
                        .font(Theme.Typography.body)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    if let error = model.verifyError {
                        ErrorCard(message: String(localized: error))
                    }
                    NeonButton(title: "account.verify.done", systemImage: "checkmark.circle",
                               isLoading: model.isCheckingEmail) {
                        Task { await model.checkEmailConfirmed() }
                    }
                    .disabled(model.isRateLimited)
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        resend(now: context.date)
                    }
                    Button {
                        model.changeEmail()
                    } label: {
                        Text("account.verify.change")
                            .font(Theme.Typography.callout.weight(.semibold))
                            .foregroundStyle(Theme.Palette.accentPrimary)
                            .lineLimit(nil)
                            .frame(minHeight: Theme.Size.hit, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(Theme.Space.xl)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func resend(now: Date) -> some View {
        let remaining = model.resendAvailableAt.map { Int(ceil($0.timeIntervalSince(now))) } ?? 0
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            SecondaryButton(title: "account.verify.resend", systemImage: "arrow.clockwise", isLoading: model.isResending) {
                Task { await model.resendConfirmation() }
            }
            .disabled(remaining > 0 || model.isRateLimited)
            if remaining > 0 {
                Text("account.verify.resendIn \(AccountForms.countdownText(seconds: remaining))")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(nil)
                    .accessibilityHidden(true)
            }
        }
    }
}

#if DEBUG
#Preview("A2") {
    NavigationStack { VerifyEmailView(model: .debug(.needsEmailConfirmation)) }
}
#endif
