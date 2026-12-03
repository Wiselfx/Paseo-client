#if canImport(UIKit)
import SwiftUI

// MARK: - Password

/// "Password for {host}" — shown only after the daemon rejected the (encrypted) hello for
/// password reasons (doc 11 §8.3). Never stored in plain settings: the Keychain on success.
public struct PairingPasswordSheet: View {
    public let host: String
    public var error: String?
    /// True while a connect attempt is in flight (S1).
    public var isAttempting: Bool
    public var onConnect: (String) -> Void

    public init(
        host: String, error: String? = nil, isAttempting: Bool = false,
        onConnect: @escaping (String) -> Void
    ) {
        self.host = host
        self.error = error
        self.isAttempting = isAttempting
        self.onConnect = onConnect
    }

    @State private var password = ""
    @FocusState private var passwordFocused: Bool

    public var body: some View {
        SheetScaffold("Password", detents: .large) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // The full host, not an inline nav title that would truncate exactly where
                    // the person must recognize which host they are unlocking.
                    Text("Password for \(host)")
                        .font(.paseo(.headline))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    SecureField("Host password", text: $password)
                        .font(.paseo(.body))
                        .textContentType(.password)
                        .submitLabel(.go)
                        .focused($passwordFocused)
                        .onSubmit { submit() }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 48)
                        .background(Palette.chip, in: .rect(cornerRadius: Radius.md))
                        .accessibilityIdentifier("pairing.password.field")
                    if let error {
                        InlineBanner(
                            .failure, title: error,
                            systemImage: "exclamationmark.triangle")
                    }
                    Button {
                        submit()
                    } label: {
                        Text("Connect").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.paseoPrimary(isWorking: isAttempting))
                    .disabled(password.isEmpty)
                    .accessibilityIdentifier("pairing.password.connect")
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
        }
        .task { passwordFocused = true }
        // A rejected password comes back fresh (S2) without re-presenting the sheet, so the
        // keyboard never drops: clear the rejected value and keep focus on the field.
        .onChange(of: isAttempting) { wasAttempting, attempting in
            guard wasAttempting, !attempting, error != nil else { return }
            password = ""
            passwordFocused = true
        }
        .onChange(of: error) { _, message in
            if let message {
                AccessibilityNotification.Announcement(message).post()
            }
        }
    }

    private func submit() {
        guard !password.isEmpty, !isAttempting else { return }
        onConnect(password)
    }
}
#endif
