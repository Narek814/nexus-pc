import SwiftUI

// Account form components (docs/design/ios-account.md, section 3; accessibility — section 5).

// MARK: - FormField

/// Labelled input on bg.sunken: the label is always visible (not a placeholder), focus ring
/// accent.primary 2 pt, error under the field (state.danger + icon), added to the VoiceOver value and announced.
struct FormField: View {
    enum Kind: Equatable {
        case email
        /// `isNew` selects `.newPassword` (sign-up, new password) or `.password`.
        case password(isNew: Bool)
        case text
    }

    let label: LocalizedStringResource
    @Binding var text: String
    var kind: Kind = .text
    var hint: LocalizedStringResource?
    var error: LocalizedStringResource?
    var onSubmit: (() -> Void)?

    @State private var isRevealed = false
    @FocusState private var isFocused: Bool
    @Environment(\.isEnabled) private var isEnabled
    private var a11y = DesignAccessibility()

    init(_ label: LocalizedStringResource, text: Binding<String>, kind: Kind = .text,
         hint: LocalizedStringResource? = nil, error: LocalizedStringResource? = nil, onSubmit: (() -> Void)? = nil) {
        self.label = label
        self._text = text
        self.kind = kind
        self.hint = hint
        self.error = error
        self.onSubmit = onSubmit
    }

    private var isPassword: Bool {
        if case .password = kind { return true }
        return false
    }

    private var errorText: String? { error.map { String(localized: $0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(label)
                .font(Theme.Typography.callout)
                .foregroundStyle(Theme.Palette.textSecondary)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            HStack(spacing: Theme.Space.s) {
                input
                    .font(Theme.Typography.body)
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .focused($isFocused)
                    .submitLabel(.continue)
                    .onSubmit { onSubmit?() }
                    .accessibilityLabel(Text(label))
                    .accessibilityValue(errorText.map { Text(verbatim: $0) } ?? Text(verbatim: ""))
                if isPassword {
                    Button {
                        isRevealed.toggle()
                    } label: {
                        Image(systemName: isRevealed ? "eye.slash" : "eye")
                            .foregroundStyle(Theme.Palette.textSecondary)
                            .frame(minWidth: Theme.Size.hit, minHeight: Theme.Size.hit)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isRevealed ? Text("account.password.hide") : Text("account.password.show"))
                }
            }
            .padding(.horizontal, Theme.Space.m)
            .frame(minHeight: Theme.Size.hit)
            .background(Theme.Palette.bgSunken, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: borderWidth)
            }
            .opacity(isEnabled ? 1 : Theme.Size.disabledOpacity)
            if let error {
                Label {
                    Text(error).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.circle.fill").accessibilityHidden(true)
                }
                .font(Theme.Typography.callout)
                .foregroundStyle(Theme.Palette.stateDanger)
                .accessibilityHidden(true)
            } else if let hint {
                Text(hint)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: errorText) { _, newValue in
            if let newValue { AccessibilityNotification.Announcement(newValue).post() }
        }
    }

    @ViewBuilder
    private var input: some View {
        switch kind {
        case .email:
            TextField(text: $text) { Text(label) }
                .textContentType(.username)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        case let .password(isNew):
            Group {
                if isRevealed {
                    TextField(text: $text) { Text(label) }
                } else {
                    SecureField(text: $text) { Text(label) }
                }
            }
            .textContentType(isNew ? .newPassword : .password)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .privacySensitive()
        case .text:
            TextField(text: $text) { Text(label) }
        }
    }

    private var borderColor: SwiftUI.Color {
        if error != nil { return Theme.Palette.stateDanger }
        return isFocused ? Theme.Palette.accentPrimary : Theme.Palette.borderSubtle
    }

    private var borderWidth: CGFloat {
        (error != nil || isFocused) ? Theme.Size.strokeCardIncreased : a11y.cardStroke
    }
}

// MARK: - CodeField

/// One monospaced field for a code (TOTP: 6 digits in 3+3; PC code: 8 characters in 4+4).
/// Visual groups only — VoiceOver reads the whole code character by character.
struct CodeField: View {
    let label: LocalizedStringResource
    @Binding var code: String
    var length = 6
    var groupSize = 3
    /// Between groups: a space for TOTP, "-" for the PC sign-in code (XXXX-XXXX).
    var separator = " "
    var isOneTimeCode = true
    var error: LocalizedStringResource?
    var isLoading = false

    @Environment(\.isEnabled) private var isEnabled
    private var a11y = DesignAccessibility()

    init(_ label: LocalizedStringResource, code: Binding<String>, length: Int = 6, groupSize: Int = 3, separator: String = " ",
         isOneTimeCode: Bool = true, error: LocalizedStringResource? = nil, isLoading: Bool = false) {
        self.label = label
        self._code = code
        self.length = length
        self.groupSize = groupSize
        self.separator = separator
        self.isOneTimeCode = isOneTimeCode
        self.error = error
        self.isLoading = isLoading
    }

    private var errorText: String? { error.map { String(localized: $0) } }

    /// Shows the code with the separator between groups; typing and pasting keep only allowed characters.
    private var grouped: Binding<String> {
        Binding(
            get: { AccountCodeFormat.grouped(code, groupSize: groupSize, separator: separator) },
            set: { newValue in
                let cleaned = isOneTimeCode
                    ? newValue.filter { $0.isASCII && $0.isNumber }
                    : newValue.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
                code = String(cleaned.prefix(length))
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(label)
                .font(Theme.Typography.callout)
                .foregroundStyle(Theme.Palette.textSecondary)
                .lineLimit(nil)
                .accessibilityHidden(true)
            HStack(spacing: Theme.Space.s) {
                TextField(text: grouped) { Text(label) }
                    .font(Theme.Typography.mono)
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .textContentType(isOneTimeCode ? .oneTimeCode : nil)
                    .keyboardType(isOneTimeCode ? .numberPad : .asciiCapable)
                    .textInputAutocapitalization(isOneTimeCode ? .never : .characters)
                    .autocorrectionDisabled()
                    .speechSpellsOutCharacters()
                    .privacySensitive()
                    .accessibilityLabel(Text(label))
                    .accessibilityValue(errorText.map { Text(verbatim: $0) } ?? Text(verbatim: code))
                if isLoading {
                    ProgressView().tint(Theme.Palette.accentPrimary)
                }
            }
            .padding(.horizontal, Theme.Space.m)
            .frame(minHeight: Theme.Size.hit)
            .background(Theme.Palette.bgSunken, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                    .strokeBorder(error != nil ? Theme.Palette.stateDanger : Theme.Palette.borderSubtle,
                                  lineWidth: error != nil ? Theme.Size.strokeCardIncreased : a11y.cardStroke)
            }
            .opacity(isEnabled ? 1 : Theme.Size.disabledOpacity)
            if let error {
                Label {
                    Text(error).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.circle.fill").accessibilityHidden(true)
                }
                .font(Theme.Typography.callout)
                .foregroundStyle(Theme.Palette.stateDanger)
                .accessibilityHidden(true)
            }
        }
        .onChange(of: errorText) { _, newValue in
            if let newValue { AccessibilityNotification.Announcement(newValue).post() }
        }
    }
}

/// Display grouping for `CodeField` (no logic beyond inserting the separator).
enum AccountCodeFormat {
    static func grouped(_ code: String, groupSize: Int, separator: String = " ") -> String {
        guard groupSize > 0 else { return code }
        var result = ""
        for (index, character) in code.enumerated() {
            if index > 0, index.isMultiple(of: groupSize) { result.append(separator) }
            result.append(character)
        }
        return result
    }
}

// MARK: - WarningBlock

/// Warning (rebind, subscription): icon + text on bg.elevated, 1 pt state.warning border.
/// Colour is not the only signal: VoiceOver reads "Warning" before the text.
struct WarningBlock: View {
    let message: LocalizedStringResource

    init(_ message: LocalizedStringResource) {
        self.message = message
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.Palette.stateWarning)
                .accessibilityHidden(true)
            Text(message)
                .font(Theme.Typography.body)
                .foregroundStyle(Theme.Palette.textPrimary)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Theme.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Palette.bgElevated, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                .strokeBorder(Theme.Palette.stateWarning, lineWidth: Theme.Size.strokeCard)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("common.warning \(String(localized: message))"))
    }
}
