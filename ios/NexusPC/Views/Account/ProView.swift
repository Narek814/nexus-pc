import NexusKit
import StoreKit
import SwiftUI

/// A10 Nexus PC Pro (docs/design/ios-account.md 2.11, E7-4). Names, prices and periods come only from StoreKit.
/// Buying needs a Nexus account; Pro is shown only from the server answer (`AccountModel`, `PurchaseCoordinator`).
/// Opened from Account; the same content (`ProContent`) is also shown by `LaunchPaywallView`.
struct ProView: View {
    let model: AccountModel

    init(model: AccountModel) {
        self.model = model
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                ProContent(model: model)
                    .padding(Theme.Space.xl)
            }
        }
        .navigationTitle(Text("pro.title"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Header, features, plans and buttons shared by `ProView` and `LaunchPaywallView`.
/// `model` is `nil` when the build has no account feature: nothing can be bought, which is said plainly.
struct ProContent: View {
    let model: AccountModel?
    @State private var selectedPlan: ProProduct = .yearly

    init(model: AccountModel?) {
        self.model = model
    }

    private var isPro: Bool { model?.snapshot?.plan == .pro }
    private var isOffline: Bool { model?.isOffline ?? false }
    private var isSignedIn: Bool { model?.snapshot != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            header
            features
            caption("pro.accountScope")
            if isOffline, let model {
                ErrorCard(message: String(localized: "account.offline"), isRetrying: model.isLoadingAccount) {
                    Task { await model.refresh() }
                }
            }
            if let model, model.isPurchaseAvailable {
                purchaseSection(model)
            } else {
                caption("pro.purchase.unavailable")
            }
            caption("pro.renewal")
            PaywallLegalLinks()
        }
        .task {
            guard let model, model.isPurchaseAvailable else { return }
            switch model.productsState {
            case .idle, .failed: await model.loadProducts()
            default: break
            }
        }
        .manageSubscriptionsSheet(isPresented: Binding(
            get: { model?.isManageSubscriptionsPresented ?? false },
            set: { model?.isManageSubscriptionsPresented = $0 }))
    }

    @ViewBuilder
    private func purchaseSection(_ model: AccountModel) -> some View {
        if isPro {
            Text("pro.active")
                .font(Theme.Typography.headline)
                .foregroundStyle(Theme.Palette.textPrimary)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            products(model)
            if isSignedIn {
                NeonButton(title: "pro.subscribe", systemImage: "star", isLoading: model.isPurchasing) {
                    Task { await model.purchase(selectedPlan) }
                }
                .disabled(!model.canPurchase)
            } else {
                // Purchase needs an account (Pro belongs to the account that owns the PCs).
                // A subscription on this Apple ID without sign-in: say so, against paying twice (ADS-1-FIX2).
                if ProSignInHint.showsExistingSubscription(isSignedIn: isSignedIn, hasLocalPro: model.hasLocalProHint) {
                    caption("pro.existingSubscription.signIn")
                }
                NeonButton(title: "pro.signInToSubscribe", systemImage: "person.crop.circle") {
                    model.presentSignIn()
                }
            }
            if model.hasLocalProHint, isSignedIn {
                caption("pro.updating")
            }
        }
        if let message = model.purchaseMessage {
            Text(message)
                .font(Theme.Typography.callout)
                .foregroundStyle(model.purchasePending ? Theme.Palette.textSecondary : Theme.Palette.stateWarning)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.updatesFrequently)
        }
        SecondaryButton(title: "pro.restore", isLoading: model.isRestoring) {
            Task { await model.restorePurchases() }
        }
        .disabled(model.isPurchasing || model.isRestoring)
        if model.hasLocalProHint {
            SecondaryButton(title: "pro.manage", systemImage: "creditcard") {
                model.isManageSubscriptionsPresented = true
            }
        }
    }

    @ViewBuilder
    private func products(_ model: AccountModel) -> some View {
        switch model.productsState {
        case .idle, .loading:
            ProgressView()
                .tint(Theme.Palette.accentPrimary)
                .frame(maxWidth: .infinity, minHeight: Theme.Size.hit)
                .accessibilityLabel(Text("pro.loading"))
        case .failed:
            ErrorCard(message: String(localized: "pro.loadFailed"), isRetrying: false) {
                Task { await model.loadProducts() }
            }
        case let .loaded(items):
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: Theme.Space.m) { planCards(items) }
                VStack(alignment: .leading, spacing: Theme.Space.m) { planCards(items) }
            }
            .disabled(isOffline || model.isPurchasing)
        }
    }

    @ViewBuilder
    private func planCards(_ items: [StoreProduct]) -> some View {
        ForEach(items) { item in
            let isSelected = item.product == selectedPlan
            Button {
                selectedPlan = item.product
            } label: {
                GlassCard(isHighlighted: isSelected) {
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        Text(verbatim: item.displayName)
                            .font(Theme.Typography.headline)
                            .foregroundStyle(Theme.Palette.textPrimary)
                        Text("pro.plan.price \(item.displayPrice) \(Self.periodText(item.period))")
                            .font(Theme.Typography.body)
                            .foregroundStyle(Theme.Palette.textSecondary)
                    }
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityValue(isSelected ? Text("pro.plan.selected") : Text(verbatim: ""))
        }
    }

    /// "1 month" / "1 месяц" in the app language, from the StoreKit period.
    static func periodText(_ period: StorePeriod) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = [.day, .weekOfMonth, .month, .year]
        formatter.maximumUnitCount = 1
        var calendar = Calendar.current
        calendar.locale = Locale.current
        formatter.calendar = calendar
        return formatter.string(from: period.dateComponents) ?? ""
    }

    private func caption(_ key: LocalizedStringResource) -> some View {
        Text(key)
            .font(Theme.Typography.caption)
            .foregroundStyle(Theme.Palette.textSecondary)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.Space.s) { ProBadge(); title }
            VStack(alignment: .leading, spacing: Theme.Space.xs) { ProBadge(); title }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var title: some View {
        Text("pro.title")
            .font(Theme.Typography.title)
            .foregroundStyle(Theme.Palette.textPrimary)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var features: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            feature("pro.feature.profiles.title")
            feature("pro.feature.files.title")
            feature("pro.feature.rgb.title")
            feature("pro.feature.automations.title")
            feature("pro.feature.monitoring.title")
            feature("pro.feature.screen.video.title")
            feature("pro.feature.noads.title")
        }
    }

    private func feature(_ key: LocalizedStringResource) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
            Image(systemName: "checkmark")
                .foregroundStyle(Theme.Palette.accentPrimary)
                .accessibilityHidden(true)
            Text(key)
                .font(Theme.Typography.body)
                .foregroundStyle(Theme.Palette.textPrimary)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Terms (EULA) and Privacy Policy next to the purchase (App Review 3.1.2). Terms fall back to Apple's
/// standard EULA when `NexusTermsURL` is not set; Privacy appears only with `NexusPrivacyURL`.
struct PaywallLegalLinks: View {
    static let appleStandardEULA = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            link("account.legal.terms", AccountLinks.terms ?? Self.appleStandardEULA)
            if let privacy = AccountLinks.privacy { link("account.legal.privacy", privacy) }
        }
    }

    private func link(_ title: LocalizedStringResource, _ url: URL) -> some View {
        Link(destination: url) {
            Text(title)
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.Palette.accentPrimary)
                .lineLimit(nil)
                .frame(minHeight: Theme.Size.hit, alignment: .leading)
                .contentShape(Rectangle())
        }
    }
}

#if DEBUG
#Preview("A10 · Free · AX5") {
    NavigationStack {
        ProView(model: .debug(signedIn: AccountSnapshot(
            email: FakeAccountService.sampleEmail, signInMethod: .password, plan: .free,
            totpEnabled: false, fetchedAt: Date())))
    }
    .environment(\.dynamicTypeSize, .accessibility5)
}
#endif
