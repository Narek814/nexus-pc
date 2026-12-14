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
    private(set) var started = false

    // MARK: Diagnostics (Settings → About → "Ad diagnostics"). No personal data; IDs are masked.

    /// Masked `GADApplicationIdentifier` (last 4 characters).
    let maskedAppID: String
    /// Last plan passed to `startIfNeeded`.
    private(set) var lastPlan: AdsGate.Plan?
    /// Short adapter states from `InitializationStatus` ("ClassName: ready/notReady").
    private(set) var adapterSummary: [String] = []
    /// UMP errors of the last start sequence, if any.
    private(set) var consentUpdateError: String?
    private(set) var consentFormError: String?
    /// Last banner load result (written by the banner delegate).
    private(set) var lastBannerResult: String?
    private(set) var lastBannerResultAt: Date?

    private init() {
        let info = Bundle.main.infoDictionary
        let appID = info?["GADApplicationIdentifier"] as? String
        let banner = info?["NexusAdBannerUnitID"] as? String
        idsConfigured = AdsGate.idsConfigured(appID: appID, bannerID: banner)
        bannerUnitID = banner ?? ""
        maskedAppID = Self.mask(appID)
    }

    static func mask(_ id: String?) -> String {
        guard let id, !id.isEmpty else { return "—" }
        return "…" + String(id.suffix(4))
    }

    /// Plan for ads (`AdsGate.plan`, NexusKit). Pro only from the account (server plan); a local StoreKit
    /// subscription does not remove ads (owner decision 2026-12-14).
    static func plan(account: AccountModel?) -> AdsGate.Plan {
        AdsGate.plan(isLive: AccountFeature.isLive, hasAccount: account != nil,
                     serverPro: account?.snapshot?.plan == .pro,
                     isLoading: account?.presence == .loading)
    }

    /// Call from `.task(id:)` of the main screen. Runs the sequence at most once per process.
    func startIfNeeded(plan: AdsGate.Plan) async {
        lastPlan = plan
        guard !started, AdsGate.shouldStartSDK(plan: plan, idsConfigured: idsConfigured) else { return }
        started = true

        let consent = ConsentInformation.shared
        do {
            try await consent.requestConsentInfoUpdate(with: RequestParameters())
        } catch {
            consentUpdateError = Self.describe(error)
            // Offline or UMP error: proceed with what UMP already knows (canRequestAds may be true from last run).
        }
        do {
            // Shows the form only when UMP says it is required (e.g. EEA/UK without a stored choice).
            try await ConsentForm.loadAndPresentIfRequired(from: Self.topViewController())
        } catch {
            consentFormError = Self.describe(error)
            // Form failed: no ads unless an earlier consent allows them.
        }
        privacyOptionsRequired = consent.privacyOptionsRequirementStatus == .required
        guard consent.canRequestAds else { return }

        await requestTrackingIfNeeded()
        recordInitialization(await MobileAds.shared.start())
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
            recordInitialization(await MobileAds.shared.start())
            isReady = true
        }
    }

    private func recordInitialization(_ status: InitializationStatus) {
        adapterSummary = status.adapterStatusesByClassName
            .sorted { $0.key < $1.key }
            .map { name, adapter in "\(name): \(adapter.state == .ready ? "ready" : "notReady")" }
    }

    func recordBannerLoaded(_ bannerView: BannerView) {
        let info = bannerView.responseInfo
        let id = info?.responseIdentifier ?? "—"
        let network = info?.loadedAdNetworkResponseInfo?.adNetworkClassName ?? "—"
        lastBannerResult = "OK id=\(id) network=\(network)"
        lastBannerResultAt = Date()
    }

    func recordBannerFailed(_ error: Error) {
        var text = "ERROR " + Self.describe(error)
        if let info = (error as NSError).userInfo.values.compactMap({ $0 as? ResponseInfo }).first {
            text += " id=\(info.responseIdentifier ?? "—")"
        }
        lastBannerResult = text
        lastBannerResultAt = Date()
    }

    static func describe(_ error: Error) -> String {
        let ns = error as NSError
        return "\(ns.domain) \(ns.code): \(ns.localizedDescription)"
    }

    /// Diagnostics as "key: value" lines. Not localized on purpose: the text is copied and sent to support.
    func diagnosticsLines() -> [(String, String)] {
        var lines: [(String, String)] = [
            ("idsConfigured", "\(idsConfigured)"),
            ("appID", maskedAppID),
            ("bannerUnitID", Self.mask(bannerUnitID)),
            ("plan", lastPlan.map { String(describing: $0) } ?? "—"),
            ("started", "\(started)"),
        ]
        if idsConfigured {
            // GMA/UMP classes are touched only when IDs exist (see the type comment).
            let consent = ConsentInformation.shared
            lines.append(("consentStatus", Self.name(consent.consentStatus)))
            lines.append(("canRequestAds", "\(consent.canRequestAds)"))
            lines.append(("privacyOptions", Self.name(consent.privacyOptionsRequirementStatus)))
        }
        lines.append(("consentUpdateError", consentUpdateError ?? "—"))
        lines.append(("consentFormError", consentFormError ?? "—"))
        lines.append(("ATT", Self.name(ATTrackingManager.trackingAuthorizationStatus)))
        lines.append(("mobileAdsReady", "\(isReady)"))
        lines.append(("adapters", adapterSummary.isEmpty ? "—" : adapterSummary.joined(separator: "; ")))
        lines.append(("lastBanner", lastBannerResult ?? "—"))
        lines.append(("lastBannerAt", lastBannerResultAt.map { $0.formatted(.iso8601) } ?? "—"))
        return lines
    }

    func diagnosticsReport() -> String {
        diagnosticsLines().map { "\($0.0): \($0.1)" }.joined(separator: "\n")
    }

    private static func name(_ status: ConsentStatus) -> String {
        switch status {
        case .unknown: return "unknown"
        case .required: return "required"
        case .notRequired: return "notRequired"
        case .obtained: return "obtained"
        @unknown default: return "raw \(status.rawValue)"
        }
    }

    private static func name(_ status: PrivacyOptionsRequirementStatus) -> String {
        switch status {
        case .unknown: return "unknown"
        case .required: return "required"
        case .notRequired: return "notRequired"
        @unknown default: return "raw \(status.rawValue)"
        }
    }

    private static func name(_ status: ATTrackingManager.AuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "notDetermined"
        case .restricted: return "restricted"
        case .denied: return "denied"
        case .authorized: return "authorized"
        @unknown default: return "raw \(status.rawValue)"
        }
    }

    /// Google Ad Inspector (opens on devices registered as test devices in AdMob).
    func presentAdInspector() {
        guard isReady else { return }
        MobileAds.shared.presentAdInspector(from: Self.topViewController()) { _ in }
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
