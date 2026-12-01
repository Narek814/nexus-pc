import NexusKit
import SwiftUI

/// Pro offer shown once per cold launch (owner decision IOS-LAUNCH-PAYWALL) when the plan is not known to be Pro.
/// Content is `ProContent` (same as A10). The close button is available immediately and swipe-down
/// dismisses the sheet (owner decision IOS-PAYWALL-CLOSE).
/// Bottom: fixed 50 pt slot for a future ad banner (`AdBannerPlaceholder`).
struct LaunchPaywallView: View {
    let model: AccountModel?
    let onClose: () -> Void

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                ScrollView {
                    ProContent(model: model)
                        .padding(.horizontal, Theme.Space.xl)
                        .padding(.bottom, Theme.Space.xl)
                        .padding(.top, Theme.Size.hit + Theme.Space.s)
                }
                AdBannerPlaceholder(isPro: model?.snapshot?.plan == .pro)
            }
        }
        .overlay(alignment: .topTrailing) {
            closeButton
                .padding(.top, Theme.Space.s)
                .padding(.trailing, Theme.Space.l)
        }
    }

    private var closeButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark")
                .font(Theme.Typography.headline)
                .foregroundStyle(Theme.Palette.textPrimary)
                .frame(width: Theme.Size.hit, height: Theme.Size.hit)
                .background(Circle().fill(Theme.Palette.bgElevated))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("paywall.close"))
    }
}

#if DEBUG
#Preview("Launch paywall") {
    LaunchPaywallView(model: nil) {}
}
#endif
