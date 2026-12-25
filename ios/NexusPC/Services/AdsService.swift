import AppTrackingTransparency
import GoogleMobileAds
import NexusKit
import Observation
import SwiftUI
import UIKit
import UserMessagingPlatform

/// Ads for the Free plan (ADS-1, owner 2026-12-14). Once per launch, after the first frame:
/// UMP consent update → consent form if required → (if ads may be requested) ATT prompt → SDK start.
/// Decisions are `AdsGate` (NexusKit, tested). No user data goes to the SDK (no PPID, no targeting).
/// Refusing ATT or consent limits nothing in the app.
///
/// Format (owner decision 2026-12-25): an interstitial after every 4 completed user actions, at most once
/// per 90 seconds, never in the first minute after launch and never over the touchpad, keyboard, PC screen,
/// a file transfer, a sheet or dialog, or pairing (`InterstitialPacing`, NexusKit, tested). The ad is shown
/// only after the agent has answered, so it never delays a command. There is no banner.
///
/// Important: Google Mobile Ads crashes at start without `GADApplicationIdentifier`, so when the IDs are
/// empty (Release by default) no GMA/UMP class is touched at all.
@MainActor
@Observable
final class AdsService {
    static let shared = AdsService()

    /// Screens and states during which an interstitial must not appear (on top of sheets and dialogs,
    /// which are detected from UIKit). Set by the screens themselves (`blocksInterstitials(_:)`).
    enum InterstitialBlocker: Hashable {
        case touchpad, keyboard, screen, pairing
    }

    /// Consent allows ads and `MobileAds` has started.
    private(set) var isReady = false
    /// UMP says a "Privacy options" entry point is required (Settings shows the row).
    private(set) var privacyOptionsRequired = false

    let interstitialUnitID: String
    let idsConfigured: Bool
    private(set) var started = false

    // MARK: Interstitial state (memory only)

    private var pacing = InterstitialPacing(launchedAt: Date())
    @ObservationIgnored private var blockers: Set<InterstitialBlocker> = []
    /// Running file transfers (uploads/downloads and whole upload batches); nested begin/end pairs.
    @ObservationIgnored private var activeTransfers = 0
    /// The preloaded ad, if any. Only ever set after `MobileAds` started (IDs present).
    private var interstitial: InterstitialAd?
    @ObservationIgnored private var fullScreenDelegate: InterstitialDelegate?
    @ObservationIgnored private var loading = false
    @ObservationIgnored private var presenting = false
    @ObservationIgnored private var loadFailures = 0
    /// After load errors: no new attempt before this moment (`InterstitialPacing.retryDelay`).
    @ObservationIgnored private var nextLoadAllowedAt: Date?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var pendingCheck: Task<Void, Never>?
    /// Pause between the agent's answer and the check, so the result toast appears first and a closing
    /// dialog has finished its animation.
    private static let checkDelay: Duration = .seconds(1)
    /// Pause after the automatic retries are used up; the next user action may try again after it.
    private static let loadCooldown: TimeInterval = 600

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
    /// Last interstitial load result and last presentation result.
    private(set) var lastLoadResult: String?
    private(set) var lastLoadResultAt: Date?
    private(set) var lastShowResult: String?
    private(set) var lastShowResultAt: Date?
    /// Last pacing decision after a user action (`InterstitialPacing.Decision`, plus "not loaded").
    private(set) var lastDecision: String?

    /// Created at app launch (`NexusPCApp.init`), so the launch grace period counts from there.
    private init() {
        let info = Bundle.main.infoDictionary
        let appID = info?["GADApplicationIdentifier"] as? String
        let interstitial = info?["NexusAdInterstitialUnitID"] as? String
        idsConfigured = AdsGate.idsConfigured(appID: appID, interstitialID: interstitial)
        interstitialUnitID = interstitial ?? ""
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
        loadInterstitialIfNeeded()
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
            loadInterstitialIfNeeded()
        }
    }

    // MARK: - Interstitial

    /// Plan right now (the account can turn Pro while the app runs).
    private var currentPlan: AdsGate.Plan { Self.plan(account: AccountModel.shared) }

    private var mayUseInterstitial: Bool {
        AdsGate.mayPresentInterstitial(plan: currentPlan, idsConfigured: idsConfigured, sdkReady: isReady)
    }

    /// A user action completed successfully (the agent answered): power command, app or profile launch,
    /// RGB apply, manual automation run, finished file/photo upload. Never call it for input, metrics or
    /// navigation. Returns at once: the ad, if any, comes after a short pause and never blocks the action.
    func userActionCompleted() {
        pacing.recordAction()
        guard mayUseInterstitial else { return }
        loadInterstitialIfNeeded()
        guard pendingCheck == nil else { return }
        pendingCheck = Task { [weak self] in
            try? await Task.sleep(for: AdsService.checkDelay)
            guard let self else { return }
            self.pendingCheck = nil
            self.presentInterstitialIfAllowed()
        }
    }

    func setInterstitialBlocker(_ blocker: InterstitialBlocker, active: Bool) {
        if active {
            blockers.insert(blocker)
        } else {
            blockers.remove(blocker)
        }
    }

    /// Paired calls around a file transfer (nesting allowed).
    func transferStarted() {
        activeTransfers += 1
    }

    func transferEnded() {
        activeTransfers = max(0, activeTransfers - 1)
    }

    private var isBlockedNow: Bool {
        !blockers.isEmpty || activeTransfers > 0 || presenting
            || UIApplication.shared.applicationState != .active || Self.isShowingModal()
    }

    private func presentInterstitialIfAllowed() {
        guard mayUseInterstitial, !presenting else { return }
        let decision = pacing.decision(now: Date(), blocked: isBlockedNow)
        guard decision == .show else {
            lastDecision = String(describing: decision)
            return
        }
        guard let ad = interstitial, let root = Self.rootViewController() else {
            // Nothing loaded: no ad this time; the counter stays, the next suitable action tries again.
            lastDecision = "show (not loaded)"
            loadInterstitialIfNeeded()
            return
        }
        lastDecision = "show"
        interstitial = nil
        presenting = true
        ad.present(from: root)
    }

    /// Preloads the next ad: after the SDK start, after each presentation or presentation error, and after
    /// load errors with a growing pause (bounded, then only on the next user action after a cooldown).
    private func loadInterstitialIfNeeded() {
        guard mayUseInterstitial, interstitial == nil, !loading, !presenting else { return }
        if let nextLoadAllowedAt, Date() < nextLoadAllowedAt { return }
        loading = true
        Task { await loadInterstitial() }
    }

    private func loadInterstitial() async {
        defer { loading = false }
        do {
            let ad = try await InterstitialAd.load(with: interstitialUnitID, request: Request())
            let delegate = fullScreenDelegate ?? InterstitialDelegate()
            fullScreenDelegate = delegate
            ad.fullScreenContentDelegate = delegate
            interstitial = ad
            loadFailures = 0
            nextLoadAllowedAt = nil
            let info: ResponseInfo? = ad.responseInfo
            let id = info?.responseIdentifier ?? "—"
            let network = info?.loadedAdNetworkResponseInfo?.adNetworkClassName ?? "—"
            lastLoadResult = "OK id=\(id) network=\(network)"
        } catch {
            loadFailures += 1
            var text = "ERROR " + Self.describe(error)
            if let info = (error as NSError).userInfo.values.compactMap({ $0 as? ResponseInfo }).first {
                text += " id=\(info.responseIdentifier ?? "—")"
            }
            lastLoadResult = text
            let delay = InterstitialPacing.retryDelay(afterFailures: loadFailures)
            nextLoadAllowedAt = Date().addingTimeInterval(delay ?? Self.loadCooldown)
            if let delay {
                retryTask?.cancel()
                retryTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(delay + 1))
                    guard !Task.isCancelled else { return }
                    self?.loadInterstitialIfNeeded()
                }
            }
        }
        lastLoadResultAt = Date()
    }

    fileprivate func interstitialWillPresent() {
        pacing.didShow(at: Date())
        lastShowResult = "presented"
        lastShowResultAt = Date()
    }

    fileprivate func interstitialFailedToPresent(_ error: Error) {
        presenting = false
        lastShowResult = "ERROR " + Self.describe(error)
        lastShowResultAt = Date()
        loadInterstitialIfNeeded()
    }

    fileprivate func interstitialDidDismiss() {
        presenting = false
        loadInterstitialIfNeeded()
    }

    private func recordInitialization(_ status: InitializationStatus) {
        adapterSummary = status.adapterStatusesByClassName
            .sorted { $0.key < $1.key }
            .map { name, adapter in "\(name): \(adapter.state == .ready ? "ready" : "notReady")" }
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
            ("interstitialUnitID", Self.mask(interstitialUnitID)),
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
        lines.append(("interstitialLoaded", "\(interstitial != nil)"))
        lines.append(("lastLoad", lastLoadResult ?? "—"))
        lines.append(("lastLoadAt", lastLoadResultAt.map { $0.formatted(.iso8601) } ?? "—"))
        lines.append(("lastShow", lastShowResult ?? "—"))
        lines.append(("lastShowAt", lastShowResultAt.map { $0.formatted(.iso8601) } ?? "—"))
        lines.append(("actionCount", "\(pacing.actionCount)/\(pacing.actionsPerAd)"))
        lines.append(("lastDecision", lastDecision ?? "—"))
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

    static func rootViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.windows.first { $0.isKeyWindow }?.rootViewController
            ?? scene?.windows.first?.rootViewController
    }

    static func topViewController() -> UIViewController? {
        var top = rootViewController()
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }

    /// Any sheet, full-screen cover, alert, confirmation dialog, paywall or system picker is on screen
    /// (SwiftUI presents them all through UIKit). No window → treated as blocked.
    static func isShowingModal() -> Bool {
        guard let root = rootViewController() else { return true }
        return root.presentedViewController != nil
    }
}

/// Google full-screen callbacks for the interstitial (main thread).
private final class InterstitialDelegate: NSObject, FullScreenContentDelegate {
    func adWillPresentFullScreenContent(_ ad: FullScreenPresentingAd) {
        MainActor.assumeIsolated { AdsService.shared.interstitialWillPresent() }
    }

    func ad(_ ad: FullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: Error) {
        MainActor.assumeIsolated { AdsService.shared.interstitialFailedToPresent(error) }
    }

    func adDidDismissFullScreenContent(_ ad: FullScreenPresentingAd) {
        MainActor.assumeIsolated { AdsService.shared.interstitialDidDismiss() }
    }
}

extension View {
    /// While this screen is on screen, no interstitial appears (it is deferred, the counter is kept).
    @MainActor
    func blocksInterstitials(_ blocker: AdsService.InterstitialBlocker) -> some View {
        onAppear { AdsService.shared.setInterstitialBlocker(blocker, active: true) }
            .onDisappear { AdsService.shared.setInterstitialBlocker(blocker, active: false) }
    }
}
