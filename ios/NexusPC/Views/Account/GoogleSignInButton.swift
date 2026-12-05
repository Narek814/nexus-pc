import AuthenticationServices
import NexusKit
import SwiftUI

/// "Sign in / Sign up / Continue with Google" (docs/design/GOOGLE_SIGN_IN.md): Google "Light" theme next to the
/// white Sign in with Apple button, same width, height and radius, so neither option is more prominent
/// (HIG, App Store 4.8). The official "G" mark (asset `GoogleG`, from Google's signin-assets.zip) is unchanged
/// and hidden from VoiceOver; the label is the button text only.
struct GoogleSignInButton: View {
    let title: LocalizedStringKey
    /// Shows a `ProgressView` instead of the text; the mark stays, the width does not change.
    var isLoading: Bool = false
    /// Minimum height; pass the same value used for the Apple button so both match.
    var minHeight: CGFloat = Theme.Brand.signInButtonHeight
    let action: () -> Void

    @ScaledMetric(relativeTo: .body) private var markSize = Theme.Brand.googleMark
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Brand.googleMarkSpacing) {
                Image("GoogleG")
                    .renderingMode(.original)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: min(markSize, Theme.Brand.googleMarkMax),
                           height: min(markSize, Theme.Brand.googleMarkMax))
                    .accessibilityHidden(true)
                ZStack {
                    // The text keeps its layout while loading so the button does not change size.
                    Text(title)
                        .font(.system(.body, weight: .semibold)) // like the Apple button's label
                        .foregroundStyle(Theme.Brand.googleText)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .opacity(isLoading ? 0 : 1)
                    if isLoading {
                        ProgressView()
                            .tint(Theme.Brand.googleText)
                    }
                }
            }
            .padding(.horizontal, Theme.Brand.googleHorizontalPadding)
            .padding(.vertical, Theme.Space.s)
            .frame(maxWidth: .infinity, minHeight: max(minHeight, Theme.Size.hit))
            .opacity(isEnabled ? 1 : Theme.Brand.googleDisabledOpacity)
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        }
        .buttonStyle(GoogleButtonStyle())
        .accessibilityLabel(Text(title))
    }

    /// `ASWebAuthenticationSession` with `callbackURLScheme` "nexuspc" and an ephemeral browser session
    /// (`prefersEphemeralWebBrowserSession = true`: no Safari cookies are shared or kept).
    @MainActor
    static func authenticate(_ session: WebAuthenticationSession, url: URL) async -> Result<URL, Error> {
        do {
            let callback = try await session.authenticate(using: url, callbackURLScheme: GoogleSignIn.callbackScheme,
                                                          preferredBrowserSession: .ephemeral)
            return .success(callback)
        } catch {
            return .failure(error)
        }
    }
}

/// White fill, 1 pt #747775 stroke; pressed = black 8 % overlay (the mark is not recoloured: the overlay sits on
/// the fill below the content). No animation, so nothing to adapt for Reduce Motion.
private struct GoogleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        configuration.label
            .background {
                ZStack {
                    shape.fill(Theme.Brand.googleFill)
                    if configuration.isPressed {
                        shape.fill(Color.black.opacity(Theme.Brand.googlePressedOverlay))
                    }
                }
            }
            .overlay {
                shape.strokeBorder(Theme.Brand.googleStroke, lineWidth: Theme.Brand.googleStrokeWidth)
            }
            .clipShape(shape)
    }
}

#if DEBUG
#Preview("Google button states") {
    VStack(spacing: 12) {
        GoogleSignInButton(title: "account.google.signIn") {}
        GoogleSignInButton(title: "account.google.signUp", isLoading: true) {}
        GoogleSignInButton(title: "account.google.continue") {}.disabled(true)
    }
    .padding()
    .background(Theme.background)
}
#endif
