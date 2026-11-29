import CoreImage.CIFilterBuiltins
import NexusKit
import SwiftUI
import UIKit

/// A4 Two-step code at sign-in (docs/design/ios-account.md 2.5). One `.oneTimeCode` field, sends itself
/// at 6 digits; a wrong code clears the field and is announced. No backup codes are promised.
struct TotpView: View {
    @Bindable var model: AccountModel
    @State private var showsLostHelp = false

    init(model: AccountModel) {
        self.model = model
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    Text("account.totp.title")
                        .font(Theme.Typography.title)
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .lineLimit(nil)
                        .accessibilityAddTraits(.isHeader)
                    Text("account.totp.body")
                        .font(Theme.Typography.body)
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                    CodeField("account.totp.title", code: $model.totpCode, error: model.totpError,
                              isLoading: model.isVerifyingTotp)
                        .disabled(model.isVerifyingTotp || model.isRateLimited)
                        .onChange(of: model.totpCode) { _, _ in
                            Task { await model.totpChanged() }
                        }
                    NeonButton(title: "account.totp.confirm", systemImage: "checkmark", isLoading: model.isVerifyingTotp) {
                        Task { await model.verifyTotp() }
                    }
                    .disabled(AccountForms.normalizeTotp(model.totpCode) == nil || model.isRateLimited)
                    // Support is the only way to reset 2FA; without a configured support link the row is hidden.
                    if let support = AccountLinks.support {
                        Button {
                            showsLostHelp.toggle()
                        } label: {
                            Text("account.totp.lost")
                                .font(Theme.Typography.callout.weight(.semibold))
                                .foregroundStyle(Theme.Palette.accentPrimary)
                                .lineLimit(nil)
                                .frame(minHeight: Theme.Size.hit, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if showsLostHelp {
                            Link(destination: support) {
                                Text("account.totp.lostBody \(support.absoluteString)")
                                    .font(Theme.Typography.callout)
                                    .foregroundStyle(Theme.Palette.textSecondary)
                                    .multilineTextAlignment(.leading)
                                    .lineLimit(nil)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(minHeight: Theme.Size.hit, alignment: .leading)
                            }
                        }
                    }
                }
                .padding(Theme.Space.xl)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A6 → Two-Step Verification, turning it on: intro → QR + key → code → done.
/// The key is `.privacySensitive()` and covered while the app is not active (app switcher).
struct TotpSetupView: View {
    @Bindable var model: AccountModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var step = Step.intro
    private var a11y = DesignAccessibility()

    enum Step { case intro, scan, verify }

    init(model: AccountModel) {
        self.model = model
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    Text("account.security.totp")
                        .font(Theme.Typography.title)
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .lineLimit(nil)
                        .accessibilityAddTraits(.isHeader)
                    if let error = model.securityError {
                        ErrorCard(message: String(localized: error))
                    }
                    Group {
                        switch step {
                        case .intro: intro
                        case .scan: scan
                        case .verify: verify
                        }
                    }
                    .transition(Theme.Motion.stepTransition(reduceMotion: a11y.reduceMotion))
                }
                .padding(Theme.Space.xl)
                .animation(Theme.Motion.standard(reduceMotion: a11y.reduceMotion), value: step)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .top) { AccountToastHost(model: model) }
        .onDisappear { model.cancelTotpEnrollment() }
        .onChange(of: model.totpEnabledJustNow) { _, done in
            if done { dismiss() }
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            Text("account.totp.setup.intro")
                .font(Theme.Typography.body)
                .foregroundStyle(Theme.Palette.textSecondary)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
            NeonButton(title: "account.totp.setup.continue", systemImage: "arrow.right", isLoading: model.isSecurityBusy) {
                Task {
                    await model.startTotpEnrollment()
                    if model.enrollment != nil { step = .scan }
                }
            }
        }
    }

    @ViewBuilder
    private var scan: some View {
        if let enrollment = model.enrollment {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                Text("account.totp.setup.scan")
                    .font(Theme.Typography.body)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                Group {
                    if scenePhase == .active, let qr = QRCodeImage.make(enrollment.otpauthURI) {
                        Image(uiImage: qr)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 240)
                            .padding(Theme.Space.m)
                            .background(SwiftUI.Color.white, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
                            .accessibilityLabel(Text("account.totp.setup.qr"))
                    } else {
                        RoundedRectangle(cornerRadius: Theme.Radius.control)
                            .fill(Theme.Palette.bgSunken)
                            .frame(width: 240, height: 240)
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity)
                .privacySensitive()
                Text(verbatim: AccountForms.groupedSecret(enrollment.secret))
                    .font(Theme.Typography.mono)
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .speechSpellsOutCharacters()
                    .privacySensitive()
                    .redacted(reason: scenePhase == .active ? [] : .privacy)
                SecondaryButton(title: "account.totp.setup.copy", systemImage: "doc.on.doc") {
                    UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: enrollment.secret]],
                                                  options: [.localOnly: true,
                                                            .expirationDate: Date().addingTimeInterval(120)])
                    model.toast = "account.totp.setup.copied"
                }
                NeonButton(title: "account.totp.setup.continue", systemImage: "arrow.right") {
                    step = .verify
                }
            }
        }
    }

    private var verify: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            Text("account.totp.setup.verify")
                .font(Theme.Typography.body)
                .foregroundStyle(Theme.Palette.textSecondary)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
            CodeField("account.totp.title", code: $model.securityCode, error: model.securityCodeError,
                      isLoading: model.isSecurityBusy)
                .disabled(model.isSecurityBusy)
                .onChange(of: model.securityCode) { _, code in
                    if AccountForms.normalizeTotp(code) != nil, !model.isSecurityBusy {
                        Task { await model.confirmTotpEnrollment() }
                    }
                }
            NeonButton(title: "account.totp.confirm", systemImage: "checkmark", isLoading: model.isSecurityBusy) {
                Task { await model.confirmTotpEnrollment() }
            }
            .disabled(AccountForms.normalizeTotp(model.securityCode) == nil)
        }
    }
}

/// QR image for the authenticator app, drawn on the device (Core Image, no network).
enum QRCodeImage {
    static func make(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

#if DEBUG
#Preview("A4") { NavigationStack { TotpView(model: .debug(.needsTotp)) } }
#Preview("A4 · AX5") {
    NavigationStack { TotpView(model: .debug(.totpInvalid)) }.environment(\.dynamicTypeSize, .accessibility5)
}
#Preview("2FA setup") {
    NavigationStack {
        TotpSetupView(model: .debug(signedIn: AccountSnapshot(
            email: FakeAccountService.sampleEmail, signInMethod: .password, plan: .free,
            totpEnabled: false, fetchedAt: Date())))
    }
}
#endif
