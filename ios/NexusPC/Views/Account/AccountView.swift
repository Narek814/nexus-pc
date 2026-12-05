import NexusKit
import SwiftUI

/// A5 Account (docs/design/ios-account.md 2.6). The account email is shown only here.
/// Rows: "Sign In on PC", "My Devices", notifications, Security, "Nexus PC Pro" (A10), "Delete Account" (A9).
struct AccountView: View {
    @Bindable var model: AccountModel
    @State private var confirmsSignOut = false
    /// Paired-PC side for My Devices (set on the More stack by `RootTabView`).
    @Environment(\.pairingContext) private var pairing

    init(model: AccountModel) {
        self.model = model
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    content
                }
                .padding(Theme.Space.xl)
            }
            .refreshable { await model.refreshWithEvents() }
        }
        .navigationTitle(Text("account.title"))
        .overlay(alignment: .top) { AccountToastHost(model: model) }
        .task { await model.refreshWithEvents() }
        .sheet(isPresented: $model.isSignInPresented) {
            SignInView(model: model)
        }
        .confirmationDialog(Text("account.signOut.confirm"), isPresented: $confirmsSignOut, titleVisibility: .visible) {
            Button("account.signOut") {
                Task { await model.signOut() }
            }
            Button("common.cancel", role: .cancel) {}
        }
        #if DEBUG
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { DebugScenarioMenu(model: model) }
        }
        #endif
    }

    @ViewBuilder
    private var content: some View {
        if !model.hasLoaded {
            LoadingState()
        } else if let snapshot = model.snapshot {
            AccountEventsBanner(account: model) // first after the screen title (ios-account.md 5)
            SectionHeader("account.title")
            accountCard(snapshot)
            if model.isOffline {
                ErrorCard(message: String(localized: "account.offline"), isRetrying: model.isLoadingAccount) {
                    Task { await model.refresh() }
                }
            } else if let error = model.accountError {
                ErrorCard(message: String(localized: error), isRetrying: model.isLoadingAccount) {
                    Task { await model.refresh() }
                }
            }
            NavigationLink {
                PcLoginView(account: model)
            } label: {
                NavRow(title: "account.pcLogin.row", systemImage: "desktopcomputer")
            }
            .buttonStyle(PressableButtonStyle())
            .disabled(model.isOffline) // needs the account server; the offline card above says why
            NavigationLink {
                MyDevicesView(account: model, pairing: pairing)
            } label: {
                NavRow(title: "account.devices.row", systemImage: "laptopcomputer.and.iphone")
            }
            .buttonStyle(PressableButtonStyle())
            .disabled(model.isOffline) // ios-account.md 2.6: off while offline, like "Sign In on PC"
            eventsRow
            NavigationLink {
                SecurityView(model: model)
            } label: {
                NavRow(title: "account.security.row", systemImage: "lock.shield")
            }
            .buttonStyle(PressableButtonStyle())
            NavigationLink {
                ProView(model: model)
            } label: {
                NavRow(title: "account.pro.row", systemImage: "star")
            }
            .buttonStyle(PressableButtonStyle())
            SecondaryButton(title: "account.signOut", systemImage: "rectangle.portrait.and.arrow.right",
                            isLoading: model.isSigningOut) {
                confirmsSignOut = true
            }
            .padding(.top, Theme.Space.l)
            NavigationLink {
                DeleteAccountView(model: model)
            } label: {
                NavRow(title: "account.delete.row", systemImage: "trash")
            }
            .buttonStyle(PressableButtonStyle())
        } else if model.isOffline {
            ErrorCard(message: String(localized: "account.offline"), isRetrying: model.isLoadingAccount) {
                Task { await model.refresh() }
            }
        } else {
            if let error = model.accountError {
                ErrorCard(message: String(localized: error), isRetrying: model.isLoadingAccount) {
                    Task { await model.refresh() }
                }
            }
            EmptyState(systemImage: "person.crop.circle", title: "account.signedOut.title",
                       message: "account.signedOut.body", actionTitle: "account.signIn",
                       actionImage: "person.crop.circle") {
                model.presentSignIn()
            }
        }
    }

    /// A8a row with the count of new notifications (none at 0, "9+" above 9). Stays on offline: A8a shows the cache.
    @ViewBuilder
    private var eventsRow: some View {
        let count = model.events.newCount
        let link = NavigationLink {
            AccountEventsView(account: model)
        } label: {
            NavRow(title: "events.row", systemImage: "bell",
                   badge: AccountEventsSeen.badgeText(count).map { NavRowBadge.count($0) } ?? NavRowBadge.none)
        }
        .buttonStyle(PressableButtonStyle())
        if count > 0 {
            link.accessibilityValue(Text("events.badge.a11y \(count)"))
        } else {
            link
        }
    }

    private func accountCard(_ snapshot: AccountSnapshot) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                Text(verbatim: snapshot.email)
                    .font(Theme.Typography.headline)
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                methodText(snapshot.signInMethod)
                    .font(Theme.Typography.callout)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(nil)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Theme.Space.s) { planText(snapshot.plan); planBadge(snapshot.plan) }
                    VStack(alignment: .leading, spacing: Theme.Space.xs) { planText(snapshot.plan); planBadge(snapshot.plan) }
                }
                if model.isOffline {
                    Text("account.cachedAt \(snapshot.fetchedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .lineLimit(nil)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func planText(_ plan: AccountPlan) -> some View {
        let name = plan == .pro ? String(localized: "account.plan.pro") : String(localized: "account.plan.free")
        return Text("account.plan \(name)")
            .font(Theme.Typography.body)
            .foregroundStyle(Theme.Palette.textPrimary)
            .lineLimit(nil)
    }

    @ViewBuilder
    private func planBadge(_ plan: AccountPlan) -> some View {
        if plan == .pro { ProBadge() }
    }

    private func methodText(_ method: SignInMethod) -> Text {
        switch method {
        case .apple: Text("account.method.apple")
        case .google: Text("account.method.google")
        case .password: Text("account.method.email")
        }
    }
}

#if DEBUG
/// Debug-only: switch the fake server's scenario (no Release counterpart; dev tool, not user-facing).
struct DebugScenarioMenu: View {
    let model: AccountModel

    var body: some View {
        if model.fake != nil {
            Menu {
                ForEach(FakeAccountService.Scenario.allCases, id: \.self) { scenario in
                    Button {
                        Task {
                            await model.setScenario(scenario)
                            await model.refreshWithEvents()
                        }
                    } label: {
                        Text(verbatim: scenario.rawValue)
                    }
                }
            } label: {
                Image(systemName: "ladybug")
                    .frame(minWidth: Theme.Size.hit, minHeight: Theme.Size.hit)
            }
            .accessibilityLabel(Text(verbatim: "Debug scenario"))
        }
    }
}

#Preview("A5 · signed out") { NavigationStack { AccountView(model: .debug()) } }
#Preview("A5 · signed in · AX5") {
    NavigationStack {
        AccountView(model: .debug(signedIn: AccountSnapshot(
            email: FakeAccountService.sampleEmail, signInMethod: .apple, plan: .pro,
            totpEnabled: false, fetchedAt: Date())))
    }
    .environment(\.dynamicTypeSize, .accessibility5)
}
#Preview("A5 · offline") { NavigationStack { AccountView(model: .debug(.offline)) } }
#endif
