import NexusKit
import SwiftUI

/// Home tab root: PC status, power, and previews of profiles and apps.
/// The power confirmation lives here only; deep links set `confirmPower` from RootTabView.
struct HomeView: View {
    let controller: PCController
    @Binding var confirmPower: PowerAction?
    let onConnect: () -> Void
    @State private var showingAllProfiles = false
    @State private var showingAllApps = false
    @State private var showingCustomDelay = false

    enum PowerAction: String, Identifiable {
        case shutdown, restart, sleep
        var id: String { rawValue }
    }

    private static let previewCount = 3

    init(controller: PCController, confirmPower: Binding<PowerAction?>, onConnect: @escaping () -> Void) {
        self.controller = controller
        _confirmPower = confirmPower
        self.onConnect = onConnect
    }

    var body: some View {
        Group {
            if controller.pc == nil {
                NoPCRoot(title: "tab.home", onConnect: onConnect)
            } else {
                content
            }
        }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirmPower != nil }, set: { if !$0 { confirmPower = nil } }), titleVisibility: .visible) {
            powerChoices
        }
        .sheet(isPresented: $showingCustomDelay) {
            ShutdownDelaySheet { delaySeconds in
                Task { await controller.perform(.shutdown(delaySeconds: delaySeconds)) }
            }
        }
        .navigationDestination(isPresented: $showingAllProfiles) { ProfilesView(controller: controller) }
        .navigationDestination(isPresented: $showingAllApps) { AppsView(controller: controller) }
    }

    private var pcName: String {
        controller.status?.name ?? controller.pc?.name ?? ""
    }

    private var content: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                    statusCard
                    powerGrid
                    if let pending = controller.pendingPower {
                        GlassCard {
                            HStack {
                                Label(pending, systemImage: "timer").foregroundStyle(Theme.textPrimary)
                                Spacer()
                                Button("power.cancelTimer") { Task { await controller.perform(.cancel) } }
                                    .foregroundStyle(Theme.cyan)
                            }
                        }
                    }
                    profilesSection
                    appsSection
                }
                .padding(Theme.Space.xl)
            }
            .refreshable { await controller.refresh() }
        }
        .navigationTitle(Text(verbatim: pcName))
    }

    // MARK: - Sections

    private var pillState: StatusPillState {
        switch controller.state {
        case .online: controller.status?.userSessionAvailable == false ? .limited : .ready
        case .connecting: .connecting
        case .offline, .notPaired: .offline
        }
    }

    private var statusCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                HStack {
                    Image(systemName: "desktopcomputer").font(.title2).foregroundStyle(Theme.cyan)
                        .accessibilityHidden(true)
                    Text(verbatim: pcName)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    DS.StatusPill(state: pillState)
                }
                if let status = controller.status, controller.state == .online {
                    Text("home.uptime \(Self.uptime(status.uptimeSeconds)) \(status.os)")
                        .font(.footnote)
                        .foregroundStyle(Theme.textMuted)
                    if !status.userSessionAvailable {
                        TrayMissingCard()
                    }
                } else if case let .offline(reason) = controller.state {
                    Text(verbatim: reason).font(.footnote).foregroundStyle(Theme.textMuted)
                }
            }
        }
    }

    private var powerGrid: some View {
        let online = controller.state == .online
        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: Theme.Space.m) {
            DS.PowerTile(title: "power.shutdown", systemImage: "power", tint: Theme.Palette.stateDanger) { confirmPower = .shutdown }
                .disabled(!(online && controller.can("power.shutdown")))
            DS.PowerTile(title: "power.restart", systemImage: "arrow.clockwise", tint: Theme.violet) { confirmPower = .restart }
                .disabled(!(online && controller.can("power.restart")))
            DS.PowerTile(title: "power.sleep", systemImage: "moon.fill", tint: Theme.cyan) { confirmPower = .sleep }
                .disabled(!(online && controller.can("power.sleep")))
            DS.PowerTile(title: "power.lock", systemImage: "lock.fill", tint: Theme.cyan) {
                Task { await controller.perform(.lock) }
            }
            .disabled(!(online && controller.can("power.lock")))
        }
    }

    private var profilesSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            SectionHeader("section.profiles", onSeeAll: { showingAllProfiles = true })
            if let lock = ProLock.check(controller.hello, feature: ProFeature.profiles) {
                // Free: the card instead of the profile row (profiles.list is Pro too).
                ProCard(feature: lock.text)
            } else if !controller.profiles.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.Space.m) {
                        ForEach(controller.profiles.prefix(Self.previewCount)) { profile in
                            ProfileCard(controller: controller, profile: profile)
                        }
                    }
                }
            }
        }
    }

    private var appsSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            SectionHeader("section.apps", onSeeAll: { showingAllApps = true })
            VStack(spacing: Theme.Space.s) {
                ForEach(controller.apps.prefix(Self.previewCount)) { app in
                    AppRow(controller: controller, app: app)
                }
            }
        }
    }

    // MARK: - Power confirmation

    private var confirmTitle: String {
        switch confirmPower {
        case .shutdown: return String(localized: "power.confirm.shutdown \(pcName)")
        case .restart: return String(localized: "power.confirm.restart \(pcName)")
        case .sleep: return String(localized: "power.confirm.sleep")
        case nil: return ""
        }
    }

    @ViewBuilder
    private var powerChoices: some View {
        switch confirmPower {
        case .shutdown:
            Button("power.shutdown.now", role: .destructive) { Task { await controller.perform(.shutdown(delaySeconds: 0)) } }
            Button("power.in10min") { Task { await controller.perform(.shutdown(delaySeconds: 600)) } }
            Button("power.in30min") { Task { await controller.perform(.shutdown(delaySeconds: 1800)) } }
            Button("power.customDelay") { showingCustomDelay = true }
        case .restart:
            Button("power.restart.now", role: .destructive) { Task { await controller.perform(.restart(delaySeconds: 0)) } }
        case .sleep:
            Button("power.sleep") { Task { await controller.perform(.sleep) } }
        case nil:
            EmptyView()
        }
        Button("common.cancel", role: .cancel) {}
    }

    // MARK: - Helpers

    /// "3 h 5 min" / "3 ч 5 мин" in the user's language.
    static func uptime(_ seconds: Int) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute]
        formatter.unitsStyle = .short
        return formatter.string(from: TimeInterval(seconds)) ?? ""
    }
}

// MARK: - Custom shutdown delay

/// Hours + minutes wheels (like the Clock timer) for a shutdown delay of up to 23 h 59 min.
/// The agent accepts 0…86400 s; the command is sent only for a non-zero delay.
private struct ShutdownDelaySheet: View {
    let onConfirm: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var hours = 1
    @State private var minutes = 0

    static func delaySeconds(hours: Int, minutes: Int) -> Int { hours * 3600 + minutes * 60 }

    private var delay: Int { Self.delaySeconds(hours: hours, minutes: minutes) }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.l) {
                        HStack(spacing: Theme.Space.s) {
                            wheel(selection: $hours, range: 0..<24,
                                  unit: "power.customDelay.hoursUnit", label: "power.customDelay.hours")
                            wheel(selection: $minutes, range: 0..<60,
                                  unit: "power.customDelay.minutesUnit", label: "power.customDelay.minutes")
                        }
                        .frame(maxWidth: .infinity)
                        // Re-rendered every minute and on every wheel change.
                        TimelineView(.everyMinute) { context in
                            Text("power.customDelay.hint \(context.date.addingTimeInterval(TimeInterval(delay)).formatted(date: .omitted, time: .shortened))")
                                .font(Theme.Typography.callout)
                                .foregroundStyle(Theme.Palette.textSecondary)
                                .multilineTextAlignment(.center)
                                .lineLimit(nil)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity)
                                .opacity(delay > 0 ? 1 : 0)
                                .accessibilityHidden(delay == 0)
                        }
                        NeonButton(title: "power.shutdown", systemImage: "power", role: .destructive) {
                            guard delay > 0 else { return }
                            onConfirm(delay)
                            dismiss()
                        }
                        .disabled(delay == 0)
                    }
                    .padding(Theme.Space.xl)
                }
            }
            .navigationTitle(Text("power.customDelay.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func wheel(selection: Binding<Int>, range: Range<Int>,
                       unit: LocalizedStringKey, label: LocalizedStringKey) -> some View {
        HStack(spacing: Theme.Space.xs) {
            Picker(selection: selection) {
                ForEach(range, id: \.self) { value in
                    Text(verbatim: "\(value)")
                        .font(Theme.Typography.metric)
                        .monospacedDigit()
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .tag(value)
                }
            } label: {
                Text(label)
            }
            .pickerStyle(.wheel)
            .labelsHidden()
            .clipped()
            .accessibilityLabel(Text(label))
            Text(unit)
                .font(Theme.Typography.headline)
                .foregroundStyle(Theme.Palette.textSecondary)
                .accessibilityHidden(true)
        }
    }
}
