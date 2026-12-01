import SwiftUI

/// Reserved slot for a future ad banner (standard 320×50). No SDK, no network, no tracking:
/// an empty frame with a thin border. Release: empty and hidden from VoiceOver. Debug: labelled "Ad".
/// Replace the body here when an ad SDK is approved.
struct AdBannerPlaceholder: View {
    static let height: CGFloat = 50

    var body: some View {
        ZStack {
            Rectangle()
                .strokeBorder(Theme.Palette.borderSubtle, lineWidth: Theme.Size.strokeCard)
            #if DEBUG
            Text(verbatim: "Ad")
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.Palette.textSecondary)
            #endif
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .accessibilityHidden(true)
    }
}
