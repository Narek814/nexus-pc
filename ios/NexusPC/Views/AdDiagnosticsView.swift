import SwiftUI
import UIKit

/// Settings → About → "Ad diagnostics" (ADS-DIAG). Service screen, shown only when ad IDs are configured.
/// Read-only state of `AdsService`; no personal data, IDs masked. Values are not localized on purpose:
/// the report is copied and sent to support.
struct AdDiagnosticsView: View {
    private var ads = AdsService.shared
    @State private var copied = false

    init() {}

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    GlassCard {
                        VStack(alignment: .leading, spacing: Theme.Space.s) {
                            ForEach(Array(ads.diagnosticsLines().enumerated()), id: \.offset) { _, line in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: line.0)
                                        .font(Theme.Typography.caption)
                                        .foregroundStyle(Theme.Palette.textSecondary)
                                    Text(verbatim: line.1)
                                        .font(Theme.Typography.body.monospaced())
                                        .foregroundStyle(Theme.Palette.textPrimary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityElement(children: .combine)
                            }
                        }
                        .textSelection(.enabled)
                    }
                    SecondaryButton(title: copied ? "adsDiag.copied" : "adsDiag.copy", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = ads.diagnosticsReport()
                        copied = true
                    }
                    if ads.isReady {
                        SecondaryButton(title: "adsDiag.inspector", systemImage: "magnifyingglass") {
                            ads.presentAdInspector()
                        }
                    }
                }
                .padding(Theme.Space.xl)
            }
        }
        .navigationTitle(Text("adsDiag.title"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
