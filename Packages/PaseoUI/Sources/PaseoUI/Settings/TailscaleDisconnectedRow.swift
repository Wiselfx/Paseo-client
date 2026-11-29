#if canImport(UIKit)
import SwiftUI

/// Tailscale while the host is not connected. Upstream renders the same neutral row with no value
/// (`tailscale-row.tsx:57-63`); the switch's space stays empty and a stale status is never shown.
struct TailscaleDisconnectedRow: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Tailscale")
                .font(.paseo(.body))
                .foregroundStyle(Palette.ink)
            // en.ts workspace.terminal.hostDisconnected
            Text("Host is not connected")
                .font(.paseo(.footnote))
                .foregroundStyle(Palette.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings.tailscale.disconnected")
    }
}
#endif
