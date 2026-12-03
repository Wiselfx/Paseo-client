#if canImport(UIKit)
import SwiftUI

/// The Form mode of the direct connection: host, port, password and TLS.
struct ConnectDirectFormFields: View {
    @Binding var host: String
    @Binding var port: String
    @Binding var password: String
    @Binding var useTLS: Bool
    let portError: String?
    let hostError: String?
    let canConnect: Bool
    let onConnect: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ConnectFormField(
                title: "Host", text: $host, prompt: "example.com or 192.0.2.10",
                symbol: "desktopcomputer", keyboard: .URL, contentType: .URL,
                identifier: "connect.host")
            RowDivider()
            ConnectFormField(
                title: "Port", text: $port, prompt: "6767", symbol: "number",
                keyboard: .numberPad, identifier: "connect.port")
            if let portError {
                ConnectErrorCaption(message: portError)
            }
            if let hostError {
                ConnectErrorCaption(message: hostError)
            }
            RowDivider()
            ConnectSecureField(
                title: "Password", text: $password, prompt: "Host password",
                identifier: "connect.password", canConnect: canConnect,
                onConnect: onConnect)
            RowDivider()
            Toggle(isOn: $useTLS) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Use TLS (wss)")
                        .font(.paseo(.body))
                    Text("For hosts behind a TLS terminator (Caddy, nginx).")
                        .font(.paseo(.caption))
                        .foregroundStyle(Palette.secondaryInk)
                }
            }
            .tint(Palette.toggleTint)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .accessibilityIdentifier("connect.tls")
        }
    }
}
#endif
