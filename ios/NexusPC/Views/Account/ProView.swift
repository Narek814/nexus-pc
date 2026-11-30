import NexusKit
import SwiftUI

/// A10 Nexus PC Pro, scaffold (docs/design/ios-account.md 2.11). No purchase until E7: "Subscribe" is off with
/// `pro.subscribe.soon`; "Restore Purchases" is visible but does nothing yet. Prices and the trial come only
/// from StoreKit (E7), so none are shown here. Opened only from Account; never shown by itself.
struct ProView: View {
    let model: AccountModel
    @State private var selectedPlan: Plan = .yearly

    enum Plan: CaseIterable, Identifiable {
        case monthly, yearly
        var id: Self { self }
        var title: LocalizedStringResource {
            switch self {
            case .monthly: return "pro.plan.monthly"
            case .yearly: return "pro.plan.yearly"
            }
        }
    }

    init(model: AccountModel) {
        self.model = model
    }

    private var isPro: Bool { model.snapshot?.plan == .pro }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    header
                    features
                    if model.isOffline {
                        ErrorCard(message: String(localized: "account.offline"), isRetrying: model.isLoadingAccount) {
                            Task { await model.refresh() }
                        }
                    }
                    if isPro {
                        Text("pro.active")
                            .font(Theme.Typography.headline)
                            .foregroundStyle(Theme.Palette.textPrimary)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        plans
                        NeonButton(title: "pro.subscribe", systemImage: "star") {}
                            .disabled(true) // purchase comes with E7
                            .accessibilityHint(Text("pro.subscribe.soon"))
                        Text("pro.subscribe.soon")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(Theme.Palette.textSecondary)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    SecondaryButton(title: "pro.restore") {}
                        .disabled(true) // StoreKit restore comes with E7
                        .accessibilityHint(Text("pro.subscribe.soon"))
                    Text("pro.renewal")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                    LegalLinks()
                }
                .padding(Theme.Space.xl)
            }
        }
        .navigationTitle(Text("pro.title"))
        .navigationBarTitleDisplayMode(.inline)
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
            feature("pro.feature.files.title")
            feature("pro.feature.rgb.title")
            feature("pro.feature.automations.title")
            feature("pro.feature.monitoring.title")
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

    /// Two options; one column at accessibility sizes. The price line stays empty until StoreKit (E7).
    private var plans: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: Theme.Space.m) { planCards }
            VStack(alignment: .leading, spacing: Theme.Space.m) { planCards }
        }
        .disabled(model.isOffline)
    }

    @ViewBuilder
    private var planCards: some View {
        ForEach(Plan.allCases) { plan in
            let isSelected = plan == selectedPlan
            Button {
                selectedPlan = plan
            } label: {
                GlassCard(isHighlighted: isSelected) {
                    Text(plan.title)
                        .font(Theme.Typography.headline)
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityValue(isSelected ? Text("pro.plan.selected") : Text(verbatim: ""))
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
