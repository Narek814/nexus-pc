import NexusKit
import SwiftUI

/// A7 Sign In on PC (docs/design/ios-account.md 2.8): code → "Is this your PC?" → link → done.
/// Logic is in `PcLoginModel` / `PcLoginFlow`; this view only shows the current step.
struct PcLoginView: View {
    @State private var model: PcLoginModel
    @Environment(\.dismiss) private var dismiss
    private var a11y = DesignAccessibility()

    init(account: AccountModel) {
        _model = State(initialValue: PcLoginModel(account: account))
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    stepContent
                        .id(stepID)
                        .transition(Theme.Motion.stepTransition(reduceMotion: a11y.reduceMotion))
                }
                .padding(Theme.Space.xl)
                .animation(Theme.Motion.standard(reduceMotion: a11y.reduceMotion), value: stepID)
            }
        }
        .navigationTitle(Text("account.pcLogin.title"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var stepID: Int {
        switch model.step {
        case .enterCode: 0
        case .check: 1
        case .confirm: 2
        case .done: 3
        case .notMine: 4
        }
    }

    @ViewBuilder
    private var stepContent: some View {
        switch model.step {
        case .enterCode: enterCode
        case let .check(request): check(request)
        case let .confirm(request): confirm(request)
        case let .done(name): done(name)
        case .notMine: notMine
        }
    }

    // MARK: Step 0

    private var enterCode: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            bodyText("account.pcLogin.enter")
            CodeField("account.pcLogin.title", code: $model.code, length: PcLoginCode.length, groupSize: 4, separator: "-",
                      isOneTimeCode: false, isLoading: model.isLoading)
                .disabled(model.isLoading)
            captionText("account.pcLogin.expiry")
            captionText("account.pcLogin.codeHint")
            errorArea
            NeonButton(title: buttonTitle("account.pcLogin.continue"), systemImage: "arrow.right",
                       isLoading: model.isLoading) {
                Task { await model.describe() }
            }
            .disabled(!model.canContinue)
        }
    }

    // MARK: Step 1

    private func check(_ request: PcLoginRequest) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            titleText(Text("account.pcLogin.check.title"))
            GlassCard {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    Image(systemName: "desktopcomputer")
                        .font(Theme.Typography.title)
                        .foregroundStyle(Theme.Palette.accentPrimary)
                        .accessibilityHidden(true)
                    Text(verbatim: request.shownName)
                        .font(Theme.Typography.title)
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("account.pcLogin.check.requested \(Self.requestedText(request.requestedAt))")
                        .font(Theme.Typography.callout)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .lineLimit(nil)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            bodyText("account.pcLogin.check.body")
            NeonButton(title: "account.pcLogin.continue", systemImage: "arrow.right") {
                model.continueToConfirm()
            }
            SecondaryButton(title: "account.pcLogin.notMineButton", systemImage: "xmark") {
                model.notMine()
            }
        }
    }

    // MARK: Step 2

    private func confirm(_ request: PcLoginRequest) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            titleText(Text("account.pcLogin.confirm.title \(request.shownName)"))
            // rebind == true or missing/not a bool → warning; only an explicit false hides it.
            if request.showsRebindWarning {
                WarningBlock("account.pcLogin.confirm.rebind")
            }
            errorArea
            NeonButton(title: buttonTitle("account.pcLogin.confirm.button"), systemImage: "link",
                       isLoading: model.isLoading) {
                Task { await model.approve() }
            }
            .disabled(!model.canApprove)
            SecondaryButton(title: "common.cancel") {
                dismiss()
            }
            .disabled(model.isLoading)
        }
    }

    // MARK: Done / not mine

    private func done(_ name: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            Image(systemName: "checkmark.circle.fill")
                .font(Theme.Typography.display)
                .foregroundStyle(Theme.Palette.stateSuccess)
                .accessibilityHidden(true)
            titleText(Text("account.pcLogin.done.title"))
            bodyText("account.pcLogin.done.body \(AccountPcName.sanitizedForDisplay(name))")
            NeonButton(title: "account.pcLogin.done.title", systemImage: "checkmark") {
                dismiss()
            }
        }
    }

    private var notMine: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            bodyText("account.pcLogin.notMine")
            SecondaryButton(title: "common.cancel") {
                dismiss()
            }
        }
    }

    // MARK: Pieces

    @ViewBuilder
    private var errorArea: some View {
        if model.isOffline {
            ErrorCard(message: String(localized: "account.offline"), isRetrying: model.isLoading) {
                Task { await model.retry() }
            }
        } else if let error = model.error {
            ErrorCard(message: String(localized: error))
        }
    }

    /// While `rate.limited`: "Try Again in %d s" on the (disabled) button.
    private func buttonTitle(_ title: LocalizedStringResource) -> LocalizedStringResource {
        guard model.retryIn > 0 else { return title }
        let text = String(format: String(localized: "error.rateLimited.retryIn"), model.retryIn)
        return LocalizedStringResource(stringLiteral: text)
    }

    private func titleText(_ text: Text) -> some View {
        text
            .font(Theme.Typography.title)
            .foregroundStyle(Theme.Palette.textPrimary)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func bodyText(_ key: LocalizedStringResource) -> some View {
        Text(key)
            .font(Theme.Typography.body)
            .foregroundStyle(Theme.Palette.textSecondary)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func captionText(_ key: LocalizedStringResource) -> some View {
        Text(key)
            .font(Theme.Typography.caption)
            .foregroundStyle(Theme.Palette.textSecondary)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// "Today at 14:02" / "сегодня, 14:02": system format, relative to today.
    static func requestedText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter.string(from: date)
    }
}

#if DEBUG
#Preview("A7 · code") {
    NavigationStack {
        PcLoginView(account: .debug(signedIn: AccountSnapshot(
            email: FakeAccountService.sampleEmail, signInMethod: .password, plan: .free,
            totpEnabled: false, fetchedAt: Date())))
    }
}
#endif
