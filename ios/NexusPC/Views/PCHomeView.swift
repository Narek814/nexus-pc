import NexusKit
import SwiftUI

/// PC tab root: PC Monitor, RGB Lighting, Files (clipboard stays inside Files).
/// RGB is Free for the device list (`rgb.status`), so the section is never gated by plan;
/// the row only gets `ProBadge` when `SectionAccess` says `rgb.sync` needs Pro.
struct PCHomeView: View {
    let controller: PCController
    let onConnect: () -> Void
    /// Bumped on dismissal so the view re-reads UserDefaults.
    @State private var dismissedTick = 0

    init(controller: PCController, onConnect: @escaping () -> Void) {
        self.controller = controller
        self.onConnect = onConnect
    }

    var body: some View {
        if controller.pc == nil {
            NoPCRoot(title: "tab.pc", onConnect: onConnect)
        } else {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: Theme.Space.m) {
                        if let key = agentUpdateHintKey {
                            AgentUpdateHint {
                                UserDefaults.standard.set(true, forKey: key)
                                dismissedTick += 1
                            }
                        }
                        row("section.monitor", "waveform.path.ecg", ["metrics.snapshot"], .monitoring) { MonitoringView(controller: controller) }
                        row("section.rgb", "light.max", ["rgb.status"], .rgb, badgeFeature: ProFeature.rgbSync) { RgbView(controller: controller) }
                        row("section.files", "arrow.up.arrow.down.square.fill", ["files.list", "clipboard.get"], .files) { FilesView(controller: controller) }
                    }
                    .padding(Theme.Space.xl)
                }
                .refreshable { await controller.refresh() }
            }
            .navigationTitle(Text("tab.pc"))
        }
    }

    /// Dismissal key when the soft "update the agent" hint should show (ENT-ON-5), else `nil`.
    /// Only for a connected agent whose hello we have; the decision is `AgentUpdateGate` in NexusKit.
    private var agentUpdateHintKey: String? {
        _ = dismissedTick
        guard let pc = controller.pc, let hello = controller.hello, case .online = controller.state,
              AgentUpdateGate.isOutdated(agentVersion: hello.agentVersion) else {
            return nil
        }
        let key = AgentUpdateGate.dismissalKey(pcId: pc.pcId.uuidString, agentVersion: hello.agentVersion)
        return UserDefaults.standard.bool(forKey: key) ? nil : key
    }

    /// `.pro` only when the section itself is reachable and step 6 of `SectionAccess` answers Pro.
    private func badge(_ commands: [String], feature: String?) -> NavRowBadge {
        guard let feature else {
            return .none
        }
        let connection: SectionAccess.Connection = switch controller.state {
        case .online: .online
        case .connecting: .connecting
        case .offline, .notPaired: .offline
        }
        let access = SectionAccess.resolve(
            isPaired: controller.pc != nil, connection: connection, capabilities: controller.capabilities,
            anyOf: commands, userSessionAvailable: controller.status?.userSessionAvailable ?? false,
            needsTray: false, hello: controller.hello, requiredFeature: feature)
        if case .pro = access {
            return .pro
        }
        return .none
    }

    private func row<Destination: View>(_ title: LocalizedStringResource, _ icon: String, _ commands: [String], _ permission: PermissionName,
                                        badgeFeature: String? = nil,
                                        @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink {
            SectionGate(controller: controller, title: title, commands: commands, permission: permission,
                        onConnect: onConnect, content: destination)
        } label: {
            NavRow(title: title, systemImage: icon, badge: badge(commands, feature: badgeFeature))
        }
        .buttonStyle(PressableButtonStyle())
    }
}

/// Soft, non-blocking hint: the agent on the PC is older than `AgentUpdateGate.minimumVersion`.
private struct AgentUpdateHint: View {
    let onDismiss: () -> Void

    var body: some View {
        GlassCard {
            HStack(alignment: .top, spacing: Theme.Space.m) {
                Image(systemName: "arrow.down.circle")
                    .font(Theme.Typography.headline)
                    .foregroundStyle(Theme.Palette.stateWarning)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    Text("agentUpdate.hint.body")
                        .font(Theme.Typography.callout)
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Link(destination: OnboardingLinks.downloadURL) {
                        Text("agentUpdate.hint.download")
                            .font(Theme.Typography.callout.weight(.semibold))
                            .foregroundStyle(Theme.Palette.accentPrimary)
                    }
                }
                Spacer(minLength: 0)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(Theme.Typography.callout)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("agentUpdate.hint.dismiss"))
            }
        }
        .accessibilityElement(children: .contain)
    }
}
