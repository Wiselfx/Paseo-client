#if canImport(UIKit)
import SwiftUI

/// URI mode has no Password field, so a host that rejected the connect asks inline here
/// (upstream 96fee23fbd: "Password for {host}", auto-focused).
struct ConnectURIPasswordField: View {
    let host: String
    @Binding var password: String

    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Password for \(host)")
                .font(.paseo(.caption, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
            SecureField(
                "Password", text: $password,
                prompt: Text("Password").foregroundStyle(Palette.captionInk)
            )
            .font(.paseo(.body))
            .textContentType(.password)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($focused)
            .submitLabel(.go)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .accessibilityLabel("Password for \(host)")
            .accessibilityIdentifier("connect.uriPassword")
        }
        .padding(.top, 4)
        .onAppear { focused = true }
    }
}
#endif
