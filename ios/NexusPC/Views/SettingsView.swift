import SwiftUI
import UIKit

/// More → Settings. Owner's decision: the app language is the iOS per-app setting, so there is no
/// switcher here and nothing is stored — the button opens the app's page in iOS Settings.
struct SettingsView: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    SectionHeader("settings.language")
                    GlassCard {
                        VStack(alignment: .leading, spacing: Theme.Space.m) {
                            Text("settings.language.note")
                                .font(Theme.Typography.callout)
                                .foregroundStyle(Theme.Palette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            SecondaryButton(title: "settings.language.openSystem", systemImage: "globe") {
                                if let url = URL(string: UIApplication.openSettingsURLString) {
                                    openURL(url)
                                }
                            }
                        }
                    }
                    SectionHeader("settings.about")
                    GlassCard {
                        Text(verbatim: String(format: String(localized: "settings.version"), PCController.appVersion))
                            .font(Theme.Typography.body)
                            .foregroundStyle(Theme.Palette.textPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
                .padding(Theme.Space.xl)
            }
        }
        .navigationTitle(Text("more.settings"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
