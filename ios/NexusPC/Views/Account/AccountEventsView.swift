import NexusKit
import SwiftUI

/// A8a Notifications (docs/design/ios-account.md 2.9a): `account_events` of kind `pc.rebound`.
/// Logic is in `AccountEventsModel` / NexusKit. PC names are server data: cleaned and shown verbatim.
struct AccountEventsView: View {
    let account: AccountModel
    private var model: AccountEventsModel { account.events }
    @Environment(\.pairingContext) private var pairing

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    content
                }
                .padding(Theme.Space.xl)
            }
            .refreshable { await refresh(announce: true) }
        }
        .navigationTitle(Text("events.row"))
        .overlay(alignment: .top) { AccountToastHost(model: account) }
        .task { await refresh(announce: false) }
        // auth.required opened A1 from here: after signing in, load again (still on A8a).
        .onChange(of: account.isSignInPresented) { _, presented in
            if !presented, account.snapshot != nil, model.lastLoadedAt == nil {
                Task { await refresh(announce: false) }
            }
        }
    }

    @MainActor
    private func refresh(announce: Bool) async {
        let model = self.model
        let hadCache = model.lastLoadedAt != nil
        let before = Set(model.events.filter { model.isNewOnScreen($0) }.map(\.id))
        let newCount = await model.loadForScreen()
        // A cached list stays; the error goes to a toast (the ErrorCard is for "nothing to show").
        if hadCache, !model.isOffline, let error = model.error {
            account.toast = error
        }
        let after = Set(model.events.filter { model.isNewOnScreen($0) }.map(\.id))
        if announce, newCount > 0, !after.isSubset(of: before) {
            AccessibilityNotification.Announcement(String(localized: "events.badge.a11y \(newCount)")).post()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            LoadingState()
        case .failed:
            if model.isOffline {
                ErrorCard(message: String(localized: "account.offline"), isRetrying: model.isLoading) {
                    Task { await refresh(announce: false) }
                }
            } else if let error = model.error {
                ErrorCard(message: String(localized: error), isRetrying: model.isLoading) {
                    Task { await refresh(announce: false) }
                }
            }
        case .empty:
            offlineCaption
            EmptyState(systemImage: "bell", title: "events.empty.title", message: "events.empty.body")
            footer
        case .loaded:
            offlineCaption
            ForEach(model.events) { event in
                EventCard(event: event, isNew: model.isNewOnScreen(event))
                NavigationLink {
                    SecurityView(model: account)
                } label: {
                    NavRow(title: "account.security.row", systemImage: "lock.shield")
                }
                .buttonStyle(PressableButtonStyle())
                .padding(.bottom, Theme.Space.s)
            }
            footer
        }
    }

    @ViewBuilder
    private var offlineCaption: some View {
        if model.isOffline, let date = model.lastLoadedAt {
            EventsCaption(Text("account.cachedAt \(date.formatted(date: .abbreviated, time: .shortened))"))
        }
    }

    @ViewBuilder
    private var footer: some View {
        EventsCaption(Text("events.rebound.reclaim"))
            .padding(.top, Theme.Space.s)
        EventsCaption(Text("events.retention"))
        NavigationLink {
            MyDevicesView(account: account, pairing: pairing)
        } label: {
            NavRow(title: "account.devices.row", systemImage: "laptopcomputer.and.iphone")
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(model.isOffline)
    }
}

// MARK: - Event card

/// One `pc.rebound`: dot + title, absolute date, body. One VoiceOver element, "New" first when new.
private struct EventCard: View {
    let event: AccountEvent
    let isNew: Bool
    @ScaledMetric(relativeTo: .headline) private var dot: CGFloat = 8

    var body: some View {
        GlassCard {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                Circle()
                    .fill(Theme.Palette.accentPrimary)
                    .frame(width: dot, height: dot)
                    .opacity(isNew ? 1 : 0)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    EventTitle(event: event)
                        .font(Theme.Typography.headline)
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: event.createdAt.formatted(date: .abbreviated, time: .shortened))
                        .font(Theme.Typography.callout)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("events.rebound.body")
                        .font(Theme.Typography.body)
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: Text {
        let date = event.createdAt.formatted(date: .long, time: .shortened)
        let main = Text(EventTitle.resource(event)) + Text(verbatim: ". \(date). ") + Text("events.rebound.body")
        return isNew ? Text("events.new") + Text(verbatim: ". ") + main : main
    }
}

/// `events.rebound.title` with the cleaned name, or `events.rebound.titleUnnamed`.
private struct EventTitle: View {
    let event: AccountEvent

    static func resource(_ event: AccountEvent) -> LocalizedStringResource {
        if let name = event.shownName { return "events.rebound.title \(name)" }
        return "events.rebound.titleUnnamed"
    }

    var body: some View {
        Text(Self.resource(event))
    }
}

private struct EventsCaption: View {
    let text: Text

    init(_ text: Text) {
        self.text = text
    }

    var body: some View {
        text
            .font(Theme.Typography.caption)
            .foregroundStyle(Theme.Palette.textSecondary)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - A5 card

/// A5 `WarningBlock` while there are new `pc.rebound` events, with "Details" → A8a.
struct AccountEventsBanner: View {
    let account: AccountModel

    var body: some View {
        let fresh = account.events.newEvents
        if !fresh.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                WarningBlock(Self.title(fresh))
                NavigationLink {
                    AccountEventsView(account: account)
                } label: {
                    Text("events.banner.open")
                        .font(Theme.Typography.headline)
                        .foregroundStyle(Theme.Palette.accentPrimary)
                        .lineLimit(nil)
                        .frame(minHeight: Theme.Size.hit, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    static func title(_ fresh: [AccountEvent]) -> LocalizedStringResource {
        if fresh.count > 1 { return "events.banner.titleMany \(fresh.count)" }
        if let name = fresh.first?.shownName { return "events.banner.title \(name)" }
        return "events.rebound.titleUnnamed"
    }
}

#if DEBUG
#Preview("A8a · one") {
    NavigationStack {
        AccountEventsView(account: .debug(.eventRebound, signedIn: AccountSnapshot(
            email: FakeAccountService.sampleEmail, signInMethod: .password, plan: .free,
            totpEnabled: false, fetchedAt: Date())))
    }
}
#Preview("A8a · many · AX5") {
    NavigationStack {
        AccountEventsView(account: .debug(.eventsMany, signedIn: AccountSnapshot(
            email: FakeAccountService.sampleEmail, signInMethod: .password, plan: .free,
            totpEnabled: false, fetchedAt: Date())))
    }
    .environment(\.dynamicTypeSize, .accessibility5)
}
#endif
