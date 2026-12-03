#if canImport(UIKit)
import SwiftUI

/// The direct-connection form: a Form / URI mode switch over the fields that mode uses.
/// `ConnectView` owns the values, the mode conversion and the validation; this view lays them out.
struct ConnectDirectForm: View {
    @Binding var host: String
    @Binding var port: String
    @Binding var password: String
    @Binding var useTLS: Bool
    @Binding var connectionURI: String
    /// Form shows host/port/password/TLS; URI shows only the address (upstream 96fee23fbd).
    @Binding var mode: DirectConnectionInput.Mode
    /// The URI's inline "Password for {host}" prompt, shown only after a rejected connect.
    let promptHost: String?
    @Binding var promptPassword: String
    /// True when saved hosts exist, so the form offers a way back to them.
    let showsBackButton: Bool
    let portError: String?
    let hostError: String?
    let uriError: String?
    let canConnect: Bool
    let onBack: () -> Void
    let onConnect: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            if showsBackButton {
                HStack {
                    Button(action: onBack) {
                        Label("Saved hosts", systemImage: "chevron.left")
                            .font(.paseo(.callout, weight: .medium))
                            .foregroundStyle(Palette.secondaryInk)
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.paseoPress)
                    .accessibilityIdentifier("connect.backToHosts")
                    Spacer()
                }
            }
            RowGroup {
                Picker("Connection mode", selection: $mode) {
                    Text("Form").tag(DirectConnectionInput.Mode.form)
                    Text("URI").tag(DirectConnectionInput.Mode.uri)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .accessibilityIdentifier("connect.mode")
                RowDivider()
                switch mode {
                case .form:
                    ConnectDirectFormFields(
                        host: $host, port: $port, password: $password, useTLS: $useTLS,
                        portError: portError, hostError: hostError, canConnect: canConnect,
                        onConnect: onConnect)
                case .uri:
                    ConnectDirectFormURI(
                        uri: $connectionURI, error: uriError,
                        promptHost: promptHost, promptPassword: $promptPassword)
                }
            }
        }
        .padding(.horizontal, 16)
    }
}
#endif
