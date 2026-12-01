import NexusKit
import SwiftUI

/// Pro offer shown once per cold launch (owner decision IOS-LAUNCH-PAYWALL) when the plan is not known to be Pro.
/// Content is `ProContent` (same as A10). The close button appears only after `closeDelaySeconds`;
/// until then a countdown ring with the number is shown and swipe-to-dismiss is disabled.
/// Bottom: fixed 50 pt slot for a future ad banner (`AdBannerPlaceholder`).
struct LaunchPaywallView: View {
    /// Seconds before the paywall can be closed. Countdown logic: `RetryCountdown` (NexusKit, tested).
    static let closeDelaySeconds = 5

    let model: AccountModel?
    let onClose: () -> Void

    @State private var countdown = RetryCountdown(retryAfter: LaunchPaywallView.closeDelaySeconds)
    private var a11y = DesignAccessibility()

    init(model: AccountModel?, onClose: @escaping () -> Void) {
        self.model = model
        self.onClose = onClose
    }

    private var canClose: Bool { !countdown.isRunning }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                ScrollView {
                    ProContent(model: model)
                        .padding(.horizontal, Theme.Space.xl)
                        .padding(.bottom, Theme.Space.xl)
                        .padding(.top, Theme.Size.hit + Theme.Space.s)
                }
                AdBannerPlaceholder(isPro: model?.snapshot?.plan == .pro)
            }
        }
        .overlay(alignment: .topTrailing) {
            closeControl
                .padding(.top, Theme.Space.s)
                .padding(.trailing, Theme.Space.l)
        }
        .interactiveDismissDisabled(true)
        .task {
            // Cancelled automatically when the view goes away.
            while countdown.isRunning {
                do {
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    return
                }
                countdown.tick()
            }
        }
    }

    @ViewBuilder
    private var closeControl: some View {
        if canClose {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(Theme.Typography.headline)
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .frame(width: Theme.Size.hit, height: Theme.Size.hit)
                    .background(Circle().fill(Theme.Palette.bgElevated))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("paywall.close"))
        } else {
            countdownRing
                .frame(width: Theme.Size.hit, height: Theme.Size.hit)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("paywall.close.countdown \(countdown.remaining)"))
        }
    }

    private var countdownRing: some View {
        let progress = Double(countdown.remaining) / Double(Self.closeDelaySeconds)
        return ZStack {
            if !a11y.reduceMotion {
                Circle()
                    .stroke(Theme.Palette.borderSubtle, lineWidth: 3)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(Theme.Palette.accentPrimary, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 1), value: countdown.remaining)
            } else {
                Circle().fill(Theme.Palette.bgElevated)
            }
            Text(verbatim: "\(countdown.remaining)")
                .font(Theme.Typography.headline)
                .monospacedDigit()
                .foregroundStyle(Theme.Palette.textSecondary)
        }
        .padding(Theme.Space.xs)
    }
}

#if DEBUG
#Preview("Launch paywall") {
    LaunchPaywallView(model: nil) {}
}
#endif
