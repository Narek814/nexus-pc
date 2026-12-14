import GoogleMobileAds
import NexusKit
import SwiftUI
import UIKit

/// Ad banner slot (standard 320×50), main screen only (ADS-1, owner 2026-12-14).
/// Decision: `AdsGate.slot` (NexusKit, tested). Every ad block must go through this view.
///
/// Ads are never shown on the Pro plan (owner decision IOS-PRO-NOADS): Pro renders `EmptyView` and takes
/// no space, so the banner disappears as soon as the plan becomes Pro. Unknown plan (still loading) → empty
/// slot without an ad request. SDK not ready / no IDs / load error → empty slot (Release: no border,
/// hidden from VoiceOver; Debug: bordered and labelled "Ad").
struct AdBannerPlaceholder: View {
    static let height: CGFloat = 50

    /// Plan for ads (`AdsService.plan(account:)`).
    let plan: AdsGate.Plan
    private var ads = AdsService.shared
    @State private var loadFailed = false

    init(plan: AdsGate.Plan) {
        self.plan = plan
    }

    private var slotState: AdsGate.Slot {
        AdsGate.slot(plan: plan, idsConfigured: ads.idsConfigured, sdkReady: ads.isReady, loadFailed: loadFailed)
    }

    var body: some View {
        switch slotState {
        case .hidden:
            EmptyView()
        case .empty:
            emptySlot
        case .banner:
            BannerSlot(unitID: ads.bannerUnitID) { loadFailed = true }
                .frame(width: 320, height: Self.height)
                .frame(maxWidth: .infinity)
        }
    }

    private var emptySlot: some View {
        ZStack {
            #if DEBUG
            Rectangle()
                .strokeBorder(Theme.Palette.borderSubtle, lineWidth: Theme.Size.strokeCard)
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

/// Google `BannerView` in SwiftUI. Created only when `AdsService` is ready (IDs present, consent allows ads).
/// No custom targeting or user data in the request.
private struct BannerSlot: UIViewRepresentable {
    let unitID: String
    let onFail: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFail: onFail) }

    func makeUIView(context: Context) -> BannerView {
        let view = BannerView(adSize: AdSizeBanner)
        view.adUnitID = unitID
        view.delegate = context.coordinator
        view.rootViewController = AdsService.topViewController()
        view.load(Request())
        return view
    }

    func updateUIView(_ uiView: BannerView, context: Context) {}

    final class Coordinator: NSObject, BannerViewDelegate {
        let onFail: () -> Void
        init(onFail: @escaping () -> Void) { self.onFail = onFail }

        func bannerViewDidReceiveAd(_ bannerView: BannerView) {
            MainActor.assumeIsolated { AdsService.shared.recordBannerLoaded(bannerView) }
        }

        func bannerView(_ bannerView: BannerView, didFailToReceiveAdWithError error: Error) {
            MainActor.assumeIsolated { AdsService.shared.recordBannerFailed(error) }
            onFail()
        }
    }
}
