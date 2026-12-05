import AuthenticationServices
import NexusKit
import SwiftUI

/// A1 Sign in / create account (docs/design/ios-account.md 2.2). Presented as a sheet from Account;
/// A2–A4 are pushed in its own stack. No "Skip" button: the first launch is not part of E6-ACC-1.
struct SignInView: View {
    /// `.sheet`: from More → Account (with Cancel). `.onboarding`: step 2 of the first launch
    /// (docs/design/navigation.md §4): no Cancel, `type.display` title.
    enum Context { case sheet, onboarding }

    @Bindable var model: AccountModel
    let context: Context
    @Environment(\.dismiss) private var dismiss

    init(model: AccountModel, context: Context = .sheet) {
        self.model = model
        self.context = context
    }

    var body: some View {
        NavigationStack(path: $model.path) {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    form.padding(Theme.Space.xl)
                }
            }
            .toolbar {
                if context == .sheet {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("common.cancel") { dismiss() }
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: AccountModel.Route.self) { route in
                switch route {
                case .verifyEmail: VerifyEmailView(model: model)
                case .totp: TotpView(model: model)
                case .reset: ResetPasswordView(model: model)
                }
            }
        }
        .overlay(alignment: .top) { AccountToastHost(model: model) }
    }

    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    /// G-2: Supabase → Google in an ephemeral web sheet; the callback goes back to the model.
    private func startGoogle() {
        guard let url = model.beginGoogleSignIn() else { return }
        Task {
            let result = await GoogleSignInButton.authenticate(webAuthenticationSession, url: url)
            await model.completeGoogle(result)
        }
    }

    /// Shared height of the Apple and Google buttons: 50 pt at the default text size, scaled with Dynamic Type.
    @ScaledMetric(relativeTo: .body) private var authButtonHeight = Theme.Brand.signInButtonHeight
    @State private var googleButtonHeight: CGFloat = 0

    private var isSignUp: Bool { model.mode == .signUp }
    private var isBusy: Bool { model.isSubmitting }

    private var form: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            // Focus order (section 5): title → explanation → Apple → email → password → show → main → mode → forgot → links.
            (isSignUp ? Text("onboarding.account.title") : Text("account.signIn"))
                .font(context == .onboarding ? Theme.Typography.display : Theme.Typography.title)
                .foregroundStyle(Theme.Palette.textPrimary)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilitySortPriority(10)
            Text("onboarding.account.why")
                .font(Theme.Typography.body)
                .foregroundStyle(Theme.Palette.textSecondary)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilitySortPriority(9)

            SignInWithAppleButton(isSignUp ? .signUp : .signIn) { request in
                model.prepareAppleRequest(request)
            } onCompletion: { result in
                Task { await model.completeApple(result) }
            }
            .signInWithAppleButtonStyle(.white)
            .frame(maxWidth: .infinity, minHeight: Theme.Size.hit)
            // Same height as the Google button, which grows when its text wraps (Dynamic Type).
            .frame(height: max(authButtonHeight, googleButtonHeight))
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .disabled(isBusy || model.isFormOffline)
            .opacity(isBusy || model.isFormOffline ? Theme.Size.disabledOpacity : 1)
            .accessibilitySortPriority(8)

            // Same size and weight as the Apple button, directly below it (App Store 4.8: Apple first-class).
            GoogleSignInButton(title: isSignUp ? "account.google.signUp" : "account.google.signIn",
                               minHeight: authButtonHeight) {
                startGoogle()
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { googleButtonHeight = $0 }
            .disabled(isBusy || model.isFormOffline) // the button dims its own content (Google: 38 %)
            .accessibilitySortPriority(8)

            HStack(spacing: Theme.Space.m) {
                divider
                Text("account.or")
                    .font(Theme.Typography.callout)
                    .foregroundStyle(Theme.Palette.textSecondary)
                divider
            }
            .accessibilityHidden(true)

            Group {
                FormField("account.email", text: $model.email, kind: .email)
                FormField("account.password", text: $model.password, kind: .password(isNew: isSignUp),
                          hint: isSignUp ? "account.password.hint" : nil,
                          error: model.passwordError) {
                    Task { await model.submit() }
                }
            }
            .disabled(isBusy)
            .accessibilitySortPriority(7)

            if model.isFormOffline {
                ErrorCard(message: String(localized: "onboarding.account.offline")) {
                    Task {
                        // Owner's decision (2026-11-29): repeat the form action when the fields are filled,
                        // otherwise just clear the offline state and check the account again.
                        let filled = AccountForms.isFilled(model.email, model.password)
                        await model.retryAfterOffline()
                        if context == .onboarding, !filled {
                            await model.refresh()
                        }
                    }
                }
            } else if let error = model.signInError {
                ErrorCard(message: String(localized: error))
                if model.offerSignIn {
                    linkButton("account.signIn") { model.switchToSignIn() }
                }
            }

            NeonButton(title: isSignUp ? "account.signUp" : "account.signIn",
                       systemImage: isSignUp ? "person.badge.plus" : "person.crop.circle",
                       isLoading: isBusy) {
                Task { await model.submit() }
            }
            .disabled(!model.canSubmit)
            .accessibilitySortPriority(6)

            VStack(alignment: .leading, spacing: 0) {
                linkButton(isSignUp ? "account.haveAccount" : "account.noAccount") { model.toggleMode() }
                if !isSignUp {
                    linkButton("account.forgot") { model.openReset() }
                }
                LegalLinks()
            }
            .disabled(isBusy)
            .accessibilitySortPriority(5)
        }
        .accessibilityElement(children: .contain)
    }

    private var divider: some View {
        Rectangle()
            .fill(Theme.Palette.borderSubtle)
            .frame(height: 1)
            .frame(maxWidth: .infinity)
    }

    private func linkButton(_ title: LocalizedStringResource, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.Typography.callout.weight(.semibold))
                .foregroundStyle(Theme.Palette.accentPrimary)
                .multilineTextAlignment(.leading)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: Theme.Size.hit, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// "Terms of Use · Privacy Policy": each part is a link only when its URL is configured (Info.plist).
/// Each name is its own catalog key (`account.legal.terms`, `account.legal.privacy`).
struct LegalLinks: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let terms = AccountLinks.terms { link("account.legal.terms", terms) }
            if let privacy = AccountLinks.privacy { link("account.legal.privacy", privacy) }
        }
    }

    private func link(_ title: LocalizedStringResource, _ url: URL) -> some View {
        Link(destination: url) {
            Text(title)
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.Palette.accentPrimary)
                .lineLimit(nil)
                .frame(minHeight: Theme.Size.hit, alignment: .leading)
                .contentShape(Rectangle())
        }
    }
}

/// Toast shown above the account screens.
struct AccountToastHost: View {
    @Bindable var model: AccountModel
    private var a11y = DesignAccessibility()

    init(model: AccountModel) {
        self.model = model
    }

    var body: some View {
        ZStack {
            if let toast = model.toast {
                Toast(toast) { model.toast = nil }
                    .transition(Toast.transition(reduceMotion: a11y.reduceMotion))
                    .id(String(localized: toast))
            }
        }
        .animation(Theme.Motion.standard(reduceMotion: a11y.reduceMotion), value: model.toast.map { String(localized: $0) })
    }
}

#if DEBUG
#Preview("A1 · sign up") { SignInView(model: .debug()) }
#Preview("A1 · sign in · AX5") {
    let model = AccountModel.debug()
    model.mode = .signIn
    return SignInView(model: model).environment(\.dynamicTypeSize, .accessibility5)
}
#Preview("A1 · RU") { SignInView(model: .debug()).environment(\.locale, Locale(identifier: "ru")) }
#endif
