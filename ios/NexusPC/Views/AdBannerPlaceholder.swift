import SwiftUI

/// Reserved slot for a future ad banner (standard 320×50). No SDK, no network, no tracking:
/// an empty frame with a thin border. Release: empty and hidden from VoiceOver. Debug: labelled "Ad".
/// Replace the body here when an ad SDK is approved.
///
/// Ads are never shown on the Pro plan (owner decision IOS-PRO-NOADS): when `isPro` is true the slot
/// renders `EmptyView` and takes no space. Every future ad block must go through this view.
/// An unknown plan counts as not Pro.
struct AdBannerPlaceholder: View {
    static let height: CGFloat = 50

    /// True when the account plan is known to be Pro. Ads are never shown then.
    let isPro: Bool

    var body: some View {
        if isPro {
            EmptyView()
        } else {
            slot
        }
    }

    private var slot: some View {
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
