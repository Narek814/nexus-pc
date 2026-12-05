import NexusKit
import SwiftUI

/// Links shown during the first launch.
enum OnboardingLinks {
    /// `{DOWNLOAD_URL}` in `onboarding.install.body` (owner's decision, 2026-12-05: site download page).
    static let downloadURL = URL(string: "https://narek814.github.io/nexus-pc/")!
}

/// First launch, four steps (docs/design/navigation.md §4). No "Skip" on any step; steps 3–4 never go back to 2.
/// The decisions (`next`) are `OnboardingGate` in NexusKit; this view only lays the steps out.
struct OnboardingFlow: View {
    let controller: PCController
    let account: AccountModel
    @Binding var step: OnboardingStep
    /// "Scan QR Code": RootTabView opens its pairing sheet (same handler as the tabs).
    let onScan: () -> Void
    /// The flow is over: show the tabs (Home).
    let onFinish: () -> Void
    private var a11y = DesignAccessibility()

    init(controller: PCController, account: AccountModel, step: Binding<OnboardingStep>,
         onScan: @escaping () -> Void, onFinish: @escaping () -> Void) {
        self.controller = controller
        self.account = account
        _step = step
        self.onScan = onScan
        self.onFinish = onFinish
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            Group {
                switch step {
                case .intro:
                    OnboardingIntroStep { advance(from: .intro) }
                case .account:
                    SignInView(model: account, context: .onboarding)
                case .install:
                    OnboardingInstallStep { advance(from: .install) }
                case .pair:
                    OnboardingPairStep(onScan: onScan, onLater: onFinish)
                }
            }
            .id(step)
            .transition(Theme.Motion.stepTransition(reduceMotion: a11y.reduceMotion))
        }
        .animation(Theme.Motion.standard(reduceMotion: a11y.reduceMotion), value: step)
        .onAppear { syncSignInPresented() }
        .onChange(of: step) { _, _ in syncSignInPresented() }
        .onChange(of: account.presence == .signedIn) { _, signedIn in
            if signedIn, step == .account {
                advance(from: .account)
            }
        }
        .onDisappear { account.isSignInPresented = false }
    }

    private func advance(from current: OnboardingStep) {
        if let next = OnboardingGate.next(after: current, hasPairedPC: controller.pc != nil) {
            step = next
        } else {
            onFinish()
        }
    }

    /// While step 2 is shown, links from account emails reuse it instead of opening a separate sheet.
    private func syncSignInPresented() {
        account.isSignInPresented = step == .account
    }
}

// MARK: - Step 1

struct OnboardingIntroStep: View {
    let onContinue: () -> Void

    init(onContinue: @escaping () -> Void) {
        self.onContinue = onContinue
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                HStack(spacing: Theme.Space.m) {
                    Image(systemName: "desktopcomputer")
                    Image(systemName: "iphone")
                }
                .font(.system(size: 56, weight: .semibold))
                .foregroundStyle(Theme.Palette.accentPrimary)
                .frame(maxWidth: .infinity)
                .padding(.top, Theme.Space.xxl)
                .accessibilityHidden(true)

                OnboardingTitle("onboarding.intro.title")

                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    point("onboarding.intro.point.power", systemImage: "power")
                    point("onboarding.intro.point.control", systemImage: "hand.point.up.left.fill")
                    point("onboarding.intro.point.local", systemImage: "house.fill")
                }

                NeonButton(title: "onboarding.continue", systemImage: "arrow.right", action: onContinue)
            }
            .padding(Theme.Space.xl)
        }
    }

    private func point(_ text: LocalizedStringResource, systemImage: String) -> some View {
        Label {
            Text(text)
                .font(Theme.Typography.body)
                .foregroundStyle(Theme.Palette.textPrimary)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(Theme.Palette.accentPrimary)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Step 3

struct OnboardingInstallStep: View {
    let onDone: () -> Void

    init(onDone: @escaping () -> Void) {
        self.onDone = onDone
    }

    /// `onboarding.install.body` with `{DOWNLOAD_URL}` replaced by the link, which is highlighted.
    private var bodyText: AttributedString {
        let url = OnboardingLinks.downloadURL.absoluteString
        let template = String(localized: "onboarding.install.body")
        var text = AttributedString(template.replacingOccurrences(of: "{DOWNLOAD_URL}", with: url))
        if let range = text.range(of: url) {
            text[range].foregroundColor = Theme.Palette.accentPrimary
            text[range].font = Theme.Typography.body.weight(.semibold)
        }
        return text
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 56, weight: .semibold))
                    .foregroundStyle(Theme.Palette.accentPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, Theme.Space.xxl)
                    .accessibilityHidden(true)

                OnboardingTitle("onboarding.install.title")

                Text(bodyText)
                    .font(Theme.Typography.body)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                ShareLink(item: OnboardingLinks.downloadURL) {
                    Label("onboarding.install.share", systemImage: "square.and.arrow.up")
                        .font(Theme.Typography.callout.weight(.semibold))
                        .foregroundStyle(Theme.Palette.accentPrimary)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: Theme.Size.hit, alignment: .leading)
                        .contentShape(Rectangle())
                }

                NeonButton(title: "onboarding.install.done", systemImage: "checkmark", action: onDone)
            }
            .padding(Theme.Space.xl)
        }
    }
}

// MARK: - Step 4

struct OnboardingPairStep: View {
    let onScan: () -> Void
    let onLater: () -> Void

    init(onScan: @escaping () -> Void, onLater: @escaping () -> Void) {
        self.onScan = onScan
        self.onLater = onLater
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                Image(systemName: "qrcode.viewfinder")
                    .font(.system(size: 56, weight: .semibold))
                    .foregroundStyle(Theme.Palette.accentPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, Theme.Space.xxl)
                    .accessibilityHidden(true)

                OnboardingTitle("onboarding.pair.title")

                Text("onboarding.pair.body")
                    .font(Theme.Typography.body)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)

                NeonButton(title: "onboarding.pair.scan", systemImage: "qrcode.viewfinder", action: onScan)

                Button(action: onLater) {
                    Text("onboarding.pair.later")
                        .font(Theme.Typography.callout.weight(.semibold))
                        .foregroundStyle(Theme.Palette.accentPrimary)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: Theme.Size.hit)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(Theme.Space.xl)
        }
    }
}

/// Step title: `type.display`, read by VoiceOver as a header.
struct OnboardingTitle: View {
    let text: LocalizedStringResource

    init(_ text: LocalizedStringResource) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(Theme.Typography.display)
            .foregroundStyle(Theme.Palette.textPrimary)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}
