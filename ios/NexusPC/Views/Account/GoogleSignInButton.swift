import AuthenticationServices
import NexusKit
import SwiftUI

/// "Continue with Google" (G-2): the same size and look as the white Sign in with Apple button next to it, so
/// neither option is more prominent (HIG, App Store 4.8). Text-only until the official Google "G" mark is added
/// to the asset catalog (Google branding guidelines; open question for ui-ux-designer).
struct GoogleSignInButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(.body, weight: .semibold)) // like the Apple button's label; scales with Dynamic Type
                .foregroundStyle(Color.black)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Color.white)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(minHeight: Theme.Size.hit)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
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
