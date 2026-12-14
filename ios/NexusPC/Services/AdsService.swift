import AppTrackingTransparency
import GoogleMobileAds
import NexusKit
import Observation
import UIKit
import UserMessagingPlatform

/// Ads for the Free plan (ADS-1, owner 2026-12-14). Once per launch, after the first frame:
/// UMP consent update → consent form if required → (if ads may be requested) ATT prompt → SDK start.
/// Decisions are `AdsGate` (NexusKit, tested). No user data goes to the SDK (no PPID, no targeting).
/// Refusing ATT or consent limits nothing in the app.
///
/// Important: Google Mobile Ads crashes at start without `GADApplicationIdentifier`, so when the IDs are
/// empty (Release by default) no GMA/UMP class is touched at all.
@MainActor
@Observable
final class AdsService {
    static let shared = AdsService()

    /// Consent allows ads and `MobileAds` has started.
    private(set) var isReady = false
    /// UMP says a "Privacy options" entry point is required (Settings shows the row).
    private(set) var privacyOptionsRequired = false

    let bannerUnitID: String
    let idsConfigured: Bool
    private var started = false

    private init() {
        let info = Bundle.main.infoDictionary
        let appID = info?["GADApplicationIdentifier"] as? String
        let banner = info?["NexusAdBannerUnitID"] as? String
        idsConfigured = AdsGate.idsConfigured(appID: appID, bannerID: banner)
        bannerUnitID = banner ?? ""
        watchEntitlementsIfNeeded()
    }

    /// Local StoreKit Pro (verified, unrevoked, unexpired entitlement on this device); `nil` until checked.
    private(set) var localPro: Bool?
    @ObservationIgnored private var entitlementsTask: Task<Void, Never>?

    /// Plan for ads (`AdsGate.plan`, NexusKit): server Pro or local StoreKit Pro → Pro; still checking → unknown.
    static func plan(account: AccountModel?) -> AdsGate.Plan {
        AdsGate.plan(isLive: AccountFeature.isLive, hasAccount: account != nil,
                     serverPro: account?.snapshot?.plan == .pro,
                     isLoading: account?.presence == .loading,
                     localPro: shared.localPro)
    }

    /// Reads `Transaction.currentEntitlements` once and again after every `Transaction.updates` event
    /// (purchase, renewal, refund, expiry), so the banner disappears as soon as Pro appears.
    private func watchEntitlementsIfNeeded() {
        guard entitlementsTask == nil else { return }
        entitlementsTask = Task { [weak self] in
            let store = StoreKitStoreService()
            await self?.refreshLocalPro(store)
            for await _ in store.updates() {
                await self?.refreshLocalPro(store)
            }
        }
    }

    private func refreshLocalPro(_ store: StoreKitStoreService) async {
        localPro = AdsGate.hasLocalPro(await store.currentEntitlements())
    }

    /// Call from `.task(id:)` of the main screen. Runs the sequence at most once per process.
    func startIfNeeded(plan: AdsGate.Plan) async {
        guard !started, AdsGate.shouldStartSDK(plan: plan, idsConfigured: idsConfigured) else { return }
        started = true

        let consent = ConsentInformation.shared
        do {
            try await consent.requestConsentInfoUpdate(with: RequestParameters())
        } catch {
            // Offline or UMP error: proceed with what UMP already knows (canRequestAds may be true from last run).
        }
        do {
            // Shows the form only when UMP says it is required (e.g. EEA/UK without a stored choice).
            try await ConsentForm.loadAndPresentIfRequired(from: Self.topViewController())
        } catch {
            // Form failed: no ads unless an earlier consent allows them.
        }
        privacyOptionsRequired = consent.privacyOptionsRequirementStatus == .required
        guard consent.canRequestAds else { return }

        await requestTrackingIfNeeded()
        _ = await MobileAds.shared.start()
        isReady = true
    }

    /// Settings → "Privacy options".
    func presentPrivacyOptions() async {
        guard idsConfigured else { return }
        do {
            try await ConsentForm.presentPrivacyOptionsForm(from: Self.topViewController())
        } catch {
            return
        }
        let consent = ConsentInformation.shared
        privacyOptionsRequired = consent.privacyOptionsRequirementStatus == .required
        if consent.canRequestAds, !isReady {
            // First SDK start in this process: the ATT prompt comes before it, as in `startIfNeeded`.
            await requestTrackingIfNeeded()
            _ = await MobileAds.shared.start()
            isReady = true
        }
    }

    /// ATT prompt only while the app is active (iOS ignores it otherwise) and only if not decided yet.
    private func requestTrackingIfNeeded() async {
        guard ATTrackingManager.trackingAuthorizationStatus == .notDetermined else { return }
        if UIApplication.shared.applicationState != .active {
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification) {
                break
            }
        }
        _ = await ATTrackingManager.requestTrackingAuthorization()
    }

    static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
            ?? scene?.windows.first?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}
