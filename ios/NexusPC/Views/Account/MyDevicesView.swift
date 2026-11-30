import NexusKit
import SwiftUI

/// What the account screens need from the paired-PC side: the controller (to tell "paired with this iPhone"
/// by `pcId`) and the existing "update address by QR" action for `ThisPCView`. Set by `RootTabView` on the
/// More stack; `nil` in previews.
struct PairingContext {
    let controller: PCController
    let onUpdateAddress: () -> Void
}

private struct PairingContextKey: EnvironmentKey {
    static var defaultValue: PairingContext? { nil }
}

extension EnvironmentValues {
    var pairingContext: PairingContext? {
        get { self[PairingContextKey.self] }
        set { self[PairingContextKey.self] = newValue }
    }
}

/// A8 My Devices (docs/design/ios-account.md 2.9): PCs in the account (server list) — not the pairing.
/// Logic is in `MyDevicesModel`; names come from the server and are shown cleaned (`AccountPc.shownName`).
struct MyDevicesView: View {
    @State private var model: MyDevicesModel
    private let account: AccountModel
    private let pairing: PairingContext?

    init(account: AccountModel, pairing: PairingContext?) {
        self.account = account
        self.pairing = pairing
        _model = State(initialValue: MyDevicesModel(account: account, controller: pairing?.controller))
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
            .refreshable { await model.load() }
        }
        .navigationTitle(Text("account.devices.row"))
        .overlay(alignment: .top) { AccountToastHost(model: account) }
        .task { await model.load() }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            LoadingState()
        case .failed:
            errorArea
        case .empty:
            errorArea
            EmptyState(systemImage: "desktopcomputer", title: "devices.empty.title", message: "devices.empty.body")
            noAccessNote
        case let .loaded(pcs):
            SectionHeader("devices.section.account")
            errorArea
            if model.isOffline, let date = model.lastLoadedAt {
                DevicesCaption(Text("account.cachedAt \(date.formatted(date: .abbreviated, time: .shortened))"))
            }
            ForEach(pcs) { pc in
                NavigationLink {
                    AccountPcCardView(model: model, pcId: pc.pcId, pairing: pairing)
                } label: {
                    AccountPcRow(pc: pc, pairedHere: model.isPairedHere(pc))
                }
                .buttonStyle(PressableButtonStyle())
            }
            noAccessNote
        }
    }

    @ViewBuilder
    private var errorArea: some View {
        if model.isOffline {
            ErrorCard(message: String(localized: "account.offline"), isRetrying: model.isLoading) {
                Task { await model.load() }
            }
        } else if let error = model.error {
            ErrorCard(message: String(localized: error), isRetrying: model.isLoading) {
                Task { await model.load() }
            }
        }
    }

    private var noAccessNote: some View {
        DevicesCaption(Text("devices.noAccess"))
            .padding(.top, Theme.Space.s)
    }
}

// MARK: - Row

/// One PC of the account: name (max 2 lines), linked date, last sign-in, "Paired with this iPhone".
private struct AccountPcRow: View {
    let pc: AccountPc
    let pairedHere: Bool

    var body: some View {
        GlassCard {
            HStack(alignment: .center, spacing: Theme.Space.m) {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text(verbatim: pc.shownName)
                        .font(Theme.Typography.headline)
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.leading)
                    if pairedHere {
                        PairedHerePill()
                    }
                    Text("devices.added \(DevicesFormat.date(pc.addedAt))")
                        .font(Theme.Typography.callout)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("devices.lastSeen \(DevicesFormat.lastSeen(pc.lastSeenAt))")
                        .font(Theme.Typography.callout)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(Theme.Typography.callout)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // VoiceOver: name, pairing status, dates — one element.
        .accessibilityElement(children: .combine)
    }
}

/// "Paired with this iPhone" in the StatusPill style (icon + text, never colour alone).
private struct PairedHerePill: View {
    @ScaledMetric(relativeTo: .caption) private var iconSize: CGFloat = 12

    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            Image(systemName: "iphone.gen3")
                .resizable()
                .scaledToFit()
                .frame(width: iconSize, height: iconSize)
                .foregroundStyle(Theme.Palette.stateSuccess)
                .accessibilityHidden(true)
            Text("devices.pairedHere")
                .font(Theme.Typography.caption.weight(.semibold))
                .foregroundStyle(Theme.Palette.textPrimary)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Theme.Space.s)
        .padding(.vertical, Theme.Space.xs)
        .background(Theme.Palette.bgElevated, in: Capsule())
    }
}

private struct DevicesCaption: View {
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

private enum DevicesFormat {
    static func date(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .omitted)
    }

    /// `last_seen_at` null → "—".
    static func lastSeen(_ date: Date?) -> String {
        guard let date else { return AccountPcName.placeholder }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        formatter.doesRelativeDateFormatting = true
        return formatter.string(from: date)
    }
}

// MARK: - PC card

/// Card of one account PC: rename, pairing with this iPhone (existing `ThisPCView`), remove from account.
private struct AccountPcCardView: View {
    let model: MyDevicesModel
    let pcId: UUID
    let pairing: PairingContext?
    @Environment(\.dismiss) private var dismiss
    @State private var isRenaming = false
    @State private var newName = ""
    @State private var confirmsRemove = false

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    if let pc = model.pc(pcId) {
                        card(pc)
                    }
                }
                .padding(Theme.Space.xl)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        // Removed here or found gone (pc.not_found): back to the list.
        .onChange(of: model.pc(pcId) == nil) { _, gone in
            if gone { dismiss() }
        }
        .sheet(isPresented: $isRenaming) {
            RenamePcSheet(model: model, pcId: pcId, name: $newName)
        }
    }

    @ViewBuilder
    private func card(_ pc: AccountPc) -> some View {
        Text(verbatim: pc.shownName)
            .font(Theme.Typography.title)
            .foregroundStyle(Theme.Palette.textPrimary)
            .lineLimit(2)
            .truncationMode(.middle)
            .accessibilityAddTraits(.isHeader)
        if model.isPairedHere(pc) {
            PairedHerePill()
        }
        if model.isOffline, let date = model.lastLoadedAt {
            DevicesCaption(Text("account.cachedAt \(date.formatted(date: .abbreviated, time: .shortened))"))
        }
        if model.isOffline {
            ErrorCard(message: String(localized: "account.offline"))
        } else if let error = model.error {
            ErrorCard(message: String(localized: error))
        }
        SecondaryButton(title: "devices.rename", systemImage: "pencil") {
            newName = pc.shownName == AccountPcName.placeholder ? "" : pc.shownName
            isRenaming = true
        }
        .disabled(!model.canModify)

        if model.isPairedHere(pc), let pairing {
            SectionHeader("devices.section.pairing")
                .padding(.top, Theme.Space.l)
            NavigationLink {
                ThisPCView(controller: pairing.controller, onUpdateAddress: pairing.onUpdateAddress)
            } label: {
                NavRow(title: "section.thisPC", systemImage: "desktopcomputer")
            }
            .buttonStyle(PressableButtonStyle())
        }

        SectionHeader("devices.section.accountActions")
            .padding(.top, Theme.Space.l)
        Button(role: .destructive) {
            confirmsRemove = true
        } label: {
            HStack(spacing: Theme.Space.s) {
                if model.isBusy {
                    ProgressView().tint(Theme.Palette.stateDanger)
                }
                Text("devices.remove")
                    .font(Theme.Typography.headline)
                    .lineLimit(nil)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Theme.Palette.stateDanger)
            .frame(maxWidth: .infinity, minHeight: Theme.Size.hit, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!model.canModify)
        .confirmationDialog(Text("devices.remove.title \(pc.shownName)"), isPresented: $confirmsRemove,
                            titleVisibility: .visible) {
            Button(role: .destructive) {
                Task { await model.unlink(pcId: pcId) }
            } label: {
                Text("devices.remove.action")
            }
            Button("common.cancel", role: .cancel) {}
        } message: {
            Text("devices.remove.body")
        }
    }
}

/// Rename: the button is off until `AccountPcName.validate` accepts the name (1–64 code points, no Cc/Cf/Zl/Zp).
private struct RenamePcSheet: View {
    let model: MyDevicesModel
    let pcId: UUID
    @Binding var name: String
    @Environment(\.dismiss) private var dismiss

    private var isValid: Bool { AccountPcName.validate(name) != nil }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.l) {
                        TextField(text: $name) { Text("devices.rename") }
                            .font(Theme.Typography.body)
                            .foregroundStyle(Theme.Palette.textPrimary)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .padding(.horizontal, Theme.Space.m)
                            .frame(minHeight: Theme.Size.hit)
                            .background(Theme.Palette.bgSunken,
                                        in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                            .accessibilityLabel(Text("devices.rename"))
                            .accessibilityHint(Text("devices.rename.hint"))
                        Text("devices.rename.hint")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(Theme.Palette.textSecondary)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityHidden(true)
                        if let error = model.error {
                            ErrorCard(message: String(localized: error))
                        }
                        NeonButton(title: "common.save", systemImage: "checkmark", isLoading: model.isBusy) {
                            Task {
                                if await model.rename(pcId: pcId, name: name) { dismiss() }
                            }
                        }
                        .disabled(!isValid || !model.canModify)
                    }
                    .padding(Theme.Space.xl)
                }
            }
            .navigationTitle(Text("devices.rename"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel") { dismiss() }
                }
            }
        }
    }
}

#if DEBUG
#Preview("A8 · list") {
    NavigationStack {
        MyDevicesView(account: .debug(signedIn: AccountSnapshot(
            email: FakeAccountService.sampleEmail, signInMethod: .password, plan: .free,
            totpEnabled: false, fetchedAt: Date())), pairing: nil)
    }
}
#Preview("A8 · empty · AX5") {
    NavigationStack {
        MyDevicesView(account: .debug(.noPcs, signedIn: AccountSnapshot(
            email: FakeAccountService.sampleEmail, signInMethod: .password, plan: .free,
            totpEnabled: false, fetchedAt: Date())), pairing: nil)
    }
    .environment(\.dynamicTypeSize, .accessibility5)
}
#endif
