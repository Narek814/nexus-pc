import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// Help → Diagnostics (docs/design/ios-screens.md, 8.3). The only screen that shows error codes and
/// the PC's own messages. The export ("Export Log") is a different, white-listed text
/// (`DiagnosticsReport`): no PC messages, PC name, ids, addresses or keys. Nothing here is saved to disk.
struct DiagnosticsView: View {
    let controller: PCController

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    GlassCard {
                        VStack(alignment: .leading, spacing: Theme.Space.m) {
                            row("diag.appVersion", value: Text(verbatim: PCController.appVersion))
                            row("diag.connection", value: Text(connectionText))
                            if let name = controller.status?.name ?? controller.pc?.name {
                                row("diag.pc", value: Text(verbatim: String(name.prefix(500))))
                            }
                            if let plan = controller.diagnosticsPlanKey {
                                row("diag.plan", value: Text(LocalizedStringKey(plan)))
                            }
                            if controller.screenJpegFallback {
                                Text("diag.screen.jpegMode")
                                    .font(Theme.Typography.callout)
                                    .foregroundStyle(Theme.Palette.textPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    if controller.pc != nil {
                        SectionHeader("diag.permissions")
                        GlassCard {
                            VStack(alignment: .leading, spacing: Theme.Space.s) {
                                let granted = controller.grantedPermissions
                                if granted.isEmpty {
                                    Text("diag.permissions.none")
                                        .font(Theme.Typography.callout)
                                        .foregroundStyle(Theme.Palette.textSecondary)
                                } else {
                                    ForEach(granted, id: \.self) { permission in
                                        Label {
                                            Text(permission.title)
                                        } icon: {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(Theme.Palette.stateSuccess)
                                                .accessibilityHidden(true)
                                        }
                                        .font(Theme.Typography.callout)
                                        .foregroundStyle(Theme.Palette.textPrimary)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    SectionHeader("diag.recentErrors")
                    GlassCard {
                        VStack(alignment: .leading, spacing: Theme.Space.m) {
                            if controller.diagnostics.isEmpty {
                                Text("diag.recentErrors.empty")
                                    .font(Theme.Typography.callout)
                                    .foregroundStyle(Theme.Palette.textSecondary)
                            } else {
                                ForEach(controller.diagnostics.reversed()) { entry in
                                    errorRow(entry)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Text("diag.export.note")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ShareLink(item: DiagnosticsExport(text: controller.diagnosticsReport()),
                              preview: SharePreview(String(localized: "diag.export"))) {
                        Label("diag.export", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: Theme.Size.hit)
                    }
                    .tint(Theme.Palette.accentPrimary)
                }
                .padding(Theme.Space.xl)
            }
        }
        .navigationTitle(Text("diag.title"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var connectionText: LocalizedStringKey {
        switch controller.state {
        case .notPaired: "diag.connection.notPaired"
        case .connecting: "status.connecting"
        case .online: "diag.connection.online"
        case .offline: "status.offline"
        }
    }

    private func row(_ title: LocalizedStringKey, value: Text) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).foregroundStyle(Theme.Palette.textSecondary)
                Spacer(minLength: Theme.Space.m)
                value.foregroundStyle(Theme.Palette.textPrimary).multilineTextAlignment(.trailing)
            }
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(title).foregroundStyle(Theme.Palette.textSecondary)
                value.foregroundStyle(Theme.Palette.textPrimary)
            }
        }
        .font(Theme.Typography.callout)
        .accessibilityElement(children: .combine)
    }

    /// Time, section and code (visible only here), then the PC's own text as is.
    private func errorRow(_ entry: PCErrorRecord) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(verbatim: [entry.date.formatted(date: .abbreviated, time: .standard), entry.section].compactMap { $0 }.joined(separator: " · "))
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.Palette.textSecondary)
            Text(verbatim: entry.code)
                .font(Theme.Typography.mono)
                .foregroundStyle(Theme.Palette.textPrimary)
            if !entry.message.isEmpty {
                Text(verbatim: String(entry.message.prefix(500)))
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .textSelection(.enabled)
        .accessibilityElement(children: .combine)
    }
}

/// The exported log as a plain-text file, built in memory (no file is written by the app).
struct DiagnosticsExport: Transferable {
    let text: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { export in
            Data(export.text.utf8)
        }
        .suggestedFileName("NexusPC-diagnostics.txt")
    }
}
