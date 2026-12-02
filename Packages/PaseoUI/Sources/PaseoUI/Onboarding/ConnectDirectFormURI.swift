#if canImport(UIKit)
import SwiftUI

/// The URI mode of the direct connection: one address, which may be a `tcp://` URI or a
/// pairing link. Connect reads only this field in this mode. A host that rejects a password
/// opens the inline "Password for {host}" prompt (upstream 96fee23fbd), since URI mode has no
/// Password field of its own.
struct ConnectDirectFormURI: View {
    @Binding var uri: String
    let error: String?
    /// Non-nil while the daemon asked for a password; names the host in the field's label.
    let promptHost: String?
    @Binding var promptPassword: String

    @FocusState private var promptFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            TextField(
                "Connection URI", text: $uri,
                prompt: Text("tcp://host:6767?ssl=true").foregroundStyle(Palette.captionInk)
            )
            .font(.paseo(.code))
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .textContentType(.URL)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .accessibilityIdentifier("connect.uri")
            if let promptHost {
                passwordPrompt(host: promptHost)
            }
            Text(
                error
                    ?? "tcp://, ws:// or wss://, or a pairing link. A pairing link opens the pairing sheet."
            )
            .font(.paseo(.caption))
            .foregroundStyle(error == nil ? Palette.secondaryInk : Palette.failureInk)
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
        .onAppear { promptFocused = promptHost != nil }
        .onChange(of: promptHost) { _, host in
            // The host just asked for a password: put the cursor there, as upstream autoFocuses.
            promptFocused = host != nil
        }
    }

    private func passwordPrompt(host: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Password for \(host)")
                .font(.paseo(.caption, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
            SecureField(
                "Password", text: $promptPassword,
                prompt: Text("Password").foregroundStyle(Palette.captionInk)
            )
            .font(.paseo(.body))
            .textContentType(.password)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($promptFocused)
            .submitLabel(.go)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .accessibilityLabel("Password for \(host)")
            .accessibilityIdentifier("connect.uriPassword")
        }
        .padding(.top, 4)
    }
}
#endif
