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

    func makeUIView(context: Context) -> BannerContainer {
        let container = BannerContainer(adSize: AdSizeBanner)
        container.banner.adUnitID = unitID
        container.banner.delegate = context.coordinator
        return container
    }

    func updateUIView(_ uiView: BannerContainer, context: Context) {
        uiView.loadIfPossible()
    }

    /// Fixed 320×50 so SwiftUI never proposes a zero size to the banner.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: BannerContainer, context: Context) -> CGSize? {
        uiView.intrinsicContentSize
    }

    /// Hosts `BannerView` at its fixed ad size and requests the ad exactly once, only after the container
    /// has non-zero bounds and is in a window (otherwise AdMob fails with "Invalid ad width or height").
    final class BannerContainer: UIView {
        let banner: BannerView
        private let fixedSize: CGSize
        private var didLoad = false

        init(adSize: AdSize) {
            banner = BannerView(adSize: adSize)
            fixedSize = adSize.size
            super.init(frame: CGRect(origin: .zero, size: adSize.size))
            banner.translatesAutoresizingMaskIntoConstraints = false
            addSubview(banner)
            NSLayoutConstraint.activate([
                banner.centerXAnchor.constraint(equalTo: centerXAnchor),
                banner.centerYAnchor.constraint(equalTo: centerYAnchor),
                banner.widthAnchor.constraint(equalToConstant: adSize.size.width),
                banner.heightAnchor.constraint(equalToConstant: adSize.size.height),
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override var intrinsicContentSize: CGSize { fixedSize }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            loadIfPossible()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            loadIfPossible()
        }

        func loadIfPossible() {
            guard !didLoad, window != nil, bounds.width > 0, bounds.height > 0 else { return }
            didLoad = true
            banner.rootViewController = AdsService.topViewController()
            banner.load(Request())
        }
    }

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
