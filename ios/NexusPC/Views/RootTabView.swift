import NexusKit
import SwiftUI

/// The five tabs (docs/design/navigation.md §2). Owns the single `PCController`, refresh,
/// the pairing sheet, deep links and the banner toast, so they work from any tab.
struct RootTabView: View {
    enum RootTab: Hashable {
        case home, control, pc, automations, more
    }

    @State private var controller = PCController()
    @State private var selection: RootTab = .home
    @State private var showingPairing = false
    @State private var pairingLink: PairingLink?
    @State private var confirmPower: HomeView.PowerAction?
    /// Same instance as More → Account (`AccountModel.shared`); `nil` when there is no account feature.
    @State private var account = AccountModel.makeDefault()
    /// First launch (E6-NAV-2): the current step once the flow has started; `nil` outside it.
    /// Leaving it happens only when the flow ends, not when the gate changes (after sign-in steps 3–4 remain).
    @State private var onboardingStep: OnboardingStep?
    /// The flow ended in this session. Session only: nothing is stored.
    @State private var onboardingDone = false
    /// Pro offer on cold launch (IOS-LAUNCH-PAYWALL).
    @State private var showingLaunchPaywall = false
    /// Once per process: set when the tabs first appear.
    @MainActor private static var launchPaywallDecided = false
    /// A deep link arrived in this process: no paywall in this run.
    @MainActor private static var openedByDeepLink = false
    /// A link that arrived while the paywall was open; handled after it closes.
    @State private var pendingURL: URL?
    /// ADS-1-FIX: the launch-paywall decision is made and the paywall is not on screen, so UMP/ATT may appear.
    @State private var adsUnlocked = false
    private static let launchPaywallLastShownKey = "launchPaywall.lastShown"
    @Environment(\.scenePhase) private var scenePhase
    private var a11y = DesignAccessibility()

    init() {}

    private var presence: AccountPresence { account?.presence ?? .signedOut }

    private var gate: Bool {
        OnboardingGate.needsOnboarding(isLive: AccountFeature.isLive, hasPairedPC: controller.pc != nil,
                                       account: presence)
    }

    /// The onboarding is on screen (started, or about to start).
    private var isOnboarding: Bool {
        !onboardingDone && (onboardingStep != nil || gate)
    }

    /// Account state not known yet: neither tabs nor onboarding flash.
    private var isWaitingForAccount: Bool {
        !onboardingDone && onboardingStep == nil && AccountFeature.isLive && controller.pc == nil
            && presence == .loading
    }

    var body: some View {
        // Read here so the sheet follows the model (Observation tracks reads made in `body`).
        let linkSheetShown = account?.isLinkSheetPresented ?? false
        Group {
            if isWaitingForAccount {
                waitingView
            } else if isOnboarding {
                // Invariant: isLive ⇒ account != nil. If it ever breaks, wait instead of showing the tabs.
                if let account {
                    OnboardingFlow(
                        controller: controller, account: account,
                        step: Binding(get: { onboardingStep ?? .intro }, set: { onboardingStep = $0 }),
                        onScan: { openPairing() },
                        onFinish: { finishOnboarding() })
                    .onAppear {
                        if onboardingStep == nil { onboardingStep = .intro }
                    }
                } else {
                    waitingView
                        .onAppear {
                            #if DEBUG
                            assertionFailure("Onboarding without an account model")
                            #endif
                        }
                }
            } else {
                tabs
            }
        }
        .sheet(isPresented: $showingPairing, onDismiss: { pairingLink = nil }) {
            PairingFlowView(initialLink: pairingLink) { pc in
                controller.paired(pc)
                if onboardingStep != nil, !onboardingDone {
                    finishOnboarding()
                }
            }
        }
        .sheet(isPresented: Binding(get: { linkSheetShown && !isOnboarding }, set: { account?.isLinkSheetPresented = $0 })) {
            if let account {
                SignInView(model: account)
            }
        }
        // Sheet (not fullScreenCover) so swipe-down dismisses it (owner decision IOS-PAYWALL-CLOSE).
        .sheet(isPresented: $showingLaunchPaywall, onDismiss: {
            // Ads consent/ATT only after the Pro offer is gone (owner decision ADS-1-FIX).
            adsUnlocked = true
            // A link that closed the paywall is handled once the cover is gone, so its sheet can present.
            if let url = pendingURL {
                pendingURL = nil
                handle(url)
            }
        }) {
            LaunchPaywallView(model: account) { showingLaunchPaywall = false }
        }
        .onChange(of: account?.snapshot?.plan == .pro) { _, isPro in
            if isPro { showingLaunchPaywall = false }
        }
        // No interstitial during pairing or the first-launch flow (sheets are also detected from UIKit).
        .onChange(of: showingPairing || isOnboarding, initial: true) { _, blocking in
            AdsService.shared.setInterstitialBlocker(.pairing, active: blocking)
        }
        .onOpenURL { url in
            // Owner decision IOS-PAYWALL-LINKS: only pairing and sign-in links cancel or close the offer.
            let dismisses = LaunchPaywallGate.linkDismissesPaywall(url)
            if dismisses { Self.openedByDeepLink = true }
            if dismisses, showingLaunchPaywall {
                pendingURL = url
                showingLaunchPaywall = false
            } else {
                handle(url)
            }
        }
        .task { await controller.refresh() }
        .task {
            if AccountFeature.isLive {
                await account?.refresh()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await controller.refresh() }
            }
        }
        .onChange(of: presence) { previous, current in
            if OnboardingGate.shouldRestart(isLive: AccountFeature.isLive, hasPairedPC: controller.pc != nil,
                                            previous: previous, current: current) {
                restartOnboarding()
            }
        }
        .onChange(of: planRefreshKey) { previous, current in
            let trigger: PlanRefresher.Trigger =
                previous.confirmations != current.confirmations ? .purchase : .connected
            Task { await controller.renewPlan(trigger, accountPlan: current.accountPlan) }
        }
    }

    /// Everything after which the plan on the PC may differ from the account's.
    private struct PlanRefreshKey: Equatable {
        let connections: Int
        let accountPlan: AccountPlan?
        let confirmations: Int
    }

    private var planRefreshKey: PlanRefreshKey {
        PlanRefreshKey(connections: controller.refreshCount, accountPlan: account?.snapshot?.plan,
                       confirmations: account?.serverConfirmations ?? 0)
    }

    private var waitingView: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ProgressView().tint(Theme.Palette.accentPrimary)
        }
    }

    /// Signed out with no paired PC: back to step 1 in the same run (no relaunch).
    private func restartOnboarding() {
        account?.isSignInPresented = false
        account?.isLinkSheetPresented = false
        onboardingDone = false
        onboardingStep = .intro
        selection = .home
    }

    private func finishOnboarding() {
        onboardingDone = true
        onboardingStep = nil
        // A link sheet held back during the flow is not shown afterwards.
        account?.isLinkSheetPresented = false
        selection = .home
    }

    /// Cold launch only (the flag lives for the process). Decision: `LaunchPaywallGate` (NexusKit, tested).
    private func decideLaunchPaywall() {
        guard !Self.launchPaywallDecided else {
            // Tabs re-appeared (e.g. after onboarding restart): the decision exists; unlock unless it is open.
            if !showingLaunchPaywall { adsUnlocked = true }
            return
        }
        Self.launchPaywallDecided = true
        let defaults = UserDefaults.standard
        let now = Date()
        let show = LaunchPaywallGate.shouldShow(
            isPro: account?.snapshot?.plan == .pro, // unknown plan counts as not Pro
            onboardingDone: !onboardingDone, // `onboardingDone` is true only if the flow ran in this process
            openedByDeepLink: Self.openedByDeepLink,
            lastShown: defaults.object(forKey: Self.launchPaywallLastShownKey) as? Date,
            now: now)
        guard show else {
            adsUnlocked = true
            return
        }
        defaults.set(now, forKey: Self.launchPaywallLastShownKey)
        // `adsUnlocked` stays false until the sheet's onDismiss.
        showingLaunchPaywall = true
    }

    private var tabs: some View {
        tabView
            .task {
                // Short grace period: a launch link (onOpenURL) and the plan usually arrive within it.
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                decideLaunchPaywall()
            }
            // Ads (ADS-1): once per launch, only after the launch-paywall decision and never over the paywall
            // (`adsUnlocked`); re-checked when the plan becomes known.
            // Pro and unknown plans never reach UMP/ATT/SDK (`AdsGate.shouldStartSDK`).
            .task(id: adsUnlocked ? adsPlan : nil) {
                guard adsUnlocked, !showingLaunchPaywall else { return }
                await AdsService.shared.startIfNeeded(plan: adsPlan)
            }
    }

    private var adsPlan: AdsGate.Plan { AdsService.plan(account: account) }

    private var tabView: some View {
        TabView(selection: $selection) {
            NavigationStack {
                HomeView(controller: controller, confirmPower: $confirmPower, onConnect: { openPairing() })
            }
            .tabItem { Label("tab.home", systemImage: "house.fill") }
            .tag(RootTab.home)

            NavigationStack {
                ControlHomeView(controller: controller, onConnect: { openPairing() })
            }
            .tabItem { Label("tab.control", systemImage: "hand.point.up.left.fill") }
            .tag(RootTab.control)

            NavigationStack {
                PCHomeView(controller: controller, onConnect: { openPairing() })
            }
            .tabItem { Label("tab.pc", systemImage: "desktopcomputer") }
            .tag(RootTab.pc)

            NavigationStack {
                AutomationsRootView(controller: controller, onConnect: { openPairing() })
            }
            .tabItem { Label("tab.automations", systemImage: "gearshape.2.fill") }
            .tag(RootTab.automations)

            NavigationStack {
                MoreView(controller: controller, onConnect: { openPairing() })
            }
            // Account → My Devices reuses ThisPCView and matches the paired PC by pcId (E6-ACC-2b).
            .environment(\.pairingContext, PairingContext(controller: controller, onUpdateAddress: { openPairing() }))
            .tabItem { Label("tab.more", systemImage: "ellipsis.circle.fill") }
            .tag(RootTab.more)
        }
        .tint(Theme.Palette.accentSecondary)
        .overlay(alignment: .top) {
            if let banner = controller.banner {
                Toast(banner) { controller.banner = nil }
                    .padding(.horizontal, Theme.Space.l)
                    .transition(Toast.transition(reduceMotion: a11y.reduceMotion))
            }
        }
        .animation(Theme.Motion.standard(reduceMotion: a11y.reduceMotion), value: controller.banner)
    }

    /// Opens the pairing sheet; `link == nil` starts with the QR scanner (also used to update the PC address).
    private func openPairing(link: PairingLink? = nil) {
        pairingLink = link
        showingPairing = true
    }

    // MARK: - Links from widgets, Live Activities and pairing QR codes

    private func handle(_ url: URL) {
        guard url.scheme == "nexuspc" else {
            return
        }
        if url.host == "auth" {
            // Account email links (E5-3). The URL carries a one-time code: never logged.
            if let account, let link = AuthLink(url: url) {
                // During the first launch the result is shown in step 2; the tab does not change.
                if !isOnboarding {
                    selection = .more
                }
                Task { await account.open(link) }
            }
            return
        }
        if url.host == "pair" {
            // Owner's decision (2026-11-29): ignored on onboarding steps 1–2, accepted on 3–4.
            if isOnboarding, onboardingStep != .install, onboardingStep != .pair {
                return
            }
            if let link = PairingLink(url.absoluteString) {
                openPairing(link: link)
            }
            return
        }
        guard url.host == "action", controller.pc != nil else {
            return
        }
        let parts = url.pathComponents.filter { $0 != "/" }
        switch parts.first ?? "" {
        case "lock":
            Task { await controller.perform(.lock) }
        case "shutdown":
            selection = .home
            confirmPower = .shutdown // never without confirmation: HomeView shows the dialog
        case "cancel":
            Task { await controller.perform(.cancel) }
        case "profile" where parts.count > 1:
            Task { await controller.runProfile(id: parts[1]) }
        default:
            break
        }
    }
}

// MARK: - Section state

/// What a section shows (ios-screens.md §2, steps 1–6). The decision is `SectionAccess` in NexusKit
/// (unit-tested); here only the permission is mapped to the app's `PermissionName`.
enum SectionState: Equatable, Sendable {
    case noPC
    case offline
    case connecting
    case permission(PermissionName)
    case trayMissing
    case pro(EntitlementState?)
    case content

    init(_ access: SectionAccess, permission: PermissionName) {
        switch access {
        case .noPC: self = .noPC
        case .offline: self = .offline
        case .connecting: self = .connecting
        case .permission: self = .permission(permission)
        case .trayMissing: self = .trayMissing
        case let .pro(state): self = .pro(state)
        case .content: self = .content
        }
    }
}

/// Shows the section itself, or the empty / offline / connecting / permission / tray / Pro state in its place.
/// The row that leads here is never hidden.
struct SectionGate<Content: View>: View {
    let controller: PCController
    let title: LocalizedStringResource
    let commands: [String]
    let permission: PermissionName
    /// The section needs the tray app on the PC (`pc.status.userSession == available`).
    let needsTray: Bool
    /// Pro feature id (docs/API.md, «Планы»); `nil` for Free sections.
    let requiredFeature: String?
    let onConnect: () -> Void
    private let content: () -> Content

    init(controller: PCController, title: LocalizedStringResource, commands: [String], permission: PermissionName,
         needsTray: Bool = false, requiredFeature: String? = nil,
         onConnect: @escaping () -> Void, @ViewBuilder content: @escaping () -> Content) {
        self.controller = controller
        self.title = title
        self.commands = commands
        self.permission = permission
        self.needsTray = needsTray
        self.requiredFeature = requiredFeature
        self.onConnect = onConnect
        self.content = content
    }

    private var state: SectionState {
        let connection: SectionAccess.Connection = switch controller.state {
        case .online: .online
        case .connecting: .connecting
        case .offline, .notPaired: .offline
        }
        let access = SectionAccess.resolve(
            isPaired: controller.pc != nil, connection: connection, capabilities: controller.capabilities,
            anyOf: commands, userSessionAvailable: controller.status?.userSessionAvailable ?? false,
            needsTray: needsTray, hello: controller.hello, requiredFeature: requiredFeature)
        return SectionState(access, permission: permission)
    }

    /// `pro.feature.<feature>.body`, or the expired / revoked text.
    private func proText(_ entitlement: EntitlementState?) -> LocalizedStringResource {
        switch entitlement {
        case .expired: "pro.expired.body"
        case .revoked: "pro.revoked.body"
        default: LocalizedStringResource(stringLiteral: "pro.feature.\(requiredFeature ?? "").body")
        }
    }

    var body: some View {
        switch state {
        case .content:
            content()
        case .noPC:
            placeholder { EmptyState.noPC(action: onConnect) }
        case .connecting:
            placeholder { LoadingState() }
        case .trayMissing:
            placeholder { TrayMissingCard() }
        case let .pro(entitlement):
            placeholder {
                // Owner's decision: no "Learn About Pro" button until the Pro screen exists.
                ProCard(feature: proText(entitlement))
            }
        case .offline:
            placeholder {
                OfflineCard(
                    isRetrying: controller.state == .connecting,
                    onRetry: { Task { await controller.refresh() } })
            }
        case let .permission(name):
            placeholder {
                PermissionCard(permission: name, isChecking: controller.state == .connecting) {
                    Task { await controller.refresh() }
                }
            }
        }
    }

    private func placeholder<P: View>(@ViewBuilder _ view: () -> P) -> some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                view().padding(Theme.Space.xl)
            }
            .refreshable { await controller.refresh() }
        }
        .navigationTitle(Text(title))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Root of a tab with no PC paired: the "No PC Connected" empty state.
struct NoPCRoot: View {
    let title: LocalizedStringResource
    let onConnect: () -> Void

    init(title: LocalizedStringResource, onConnect: @escaping () -> Void) {
        self.title = title
        self.onConnect = onConnect
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                EmptyState.noPC(action: onConnect).padding(.top, Theme.Space.xxl)
            }
        }
        .navigationTitle(Text(title))
    }
}

// MARK: - Automations tab

/// Automations tab root: the automations list, with History one row above it.
struct AutomationsRootView: View {
    let controller: PCController
    let onConnect: () -> Void

    init(controller: PCController, onConnect: @escaping () -> Void) {
        self.controller = controller
        self.onConnect = onConnect
    }

    var body: some View {
        if controller.pc == nil {
            NoPCRoot(title: "tab.automations", onConnect: onConnect)
        } else {
            SectionGate(controller: controller, title: "section.automations", commands: ["automations.list"],
                        permission: .automation, onConnect: onConnect) {
                AutomationsView(controller: controller)
            }
            .safeAreaInset(edge: .top) {
                NavigationLink {
                    // The agent checks history.list against the "monitoring" permission (CommandCatalog.cs).
                    SectionGate(controller: controller, title: "section.history", commands: ["history.list"],
                                permission: .monitoring, onConnect: onConnect) {
                        HistoryView(controller: controller)
                    }
                } label: {
                    NavRow(title: "section.history", systemImage: "clock.arrow.circlepath")
                }
                .buttonStyle(PressableButtonStyle())
                .padding(.horizontal, Theme.Space.xl)
                .padding(.vertical, Theme.Space.s)
                .background(Theme.background)
            }
        }
    }
}
