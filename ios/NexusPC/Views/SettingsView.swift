import NexusKit
import SwiftUI
import UIKit

/// More → Settings. Owner's decision: the app language is the iOS per-app setting, so there is no
/// switcher here and nothing is stored — the button opens the app's page in iOS Settings.
struct SettingsView: View {
    @Environment(\.openURL) private var openURL
    private var ads = AdsService.shared
    @State private var isPresentingPrivacy = false

    init() {}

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
                    // Ads consent (ADS-1): only when UMP requires an entry point and the user is not Pro.
                    if AdsGate.showsPrivacyOptions(plan: AdsService.plan(account: AccountModel.shared),
                                                   idsConfigured: ads.idsConfigured,
                                                   privacyOptionsRequired: ads.privacyOptionsRequired) {
                        SectionHeader("settings.privacy")
                        GlassCard {
                            VStack(alignment: .leading, spacing: Theme.Space.m) {
                                Text("settings.privacyOptions.note")
                                    .font(Theme.Typography.callout)
                                    .foregroundStyle(Theme.Palette.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                SecondaryButton(title: "settings.privacyOptions", systemImage: "hand.raised",
                                                isLoading: isPresentingPrivacy) {
                                    guard !isPresentingPrivacy else { return }
                                    isPresentingPrivacy = true
                                    Task {
                                        await ads.presentPrivacyOptions()
                                        isPresentingPrivacy = false
                                    }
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
                    // Service screen (ADS-DIAG): a regular visible row, only when ad IDs are in the build.
                    if ads.idsConfigured {
                        NavigationLink {
                            AdDiagnosticsView()
                        } label: {
                            NavRow(title: "adsDiag.title", systemImage: "stethoscope")
                        }
                        .buttonStyle(PressableButtonStyle())
                    }
                }
                .padding(Theme.Space.xl)
            }
        }
        .navigationTitle(Text("more.settings"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
