#if canImport(UIKit)
import SwiftUI

/// The address another device on the same tailnet enters, nested under the Tailscale row. Tapping
/// copies it (upstream `TailscaleAddress`, `devices-tailscale-address`).
struct TailscaleAddressRow: View {
    let address: String

    @Environment(\.toast) private var toast

    var body: some View {
        Button(action: copy) {
            HStack(spacing: Space.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(address)
                        .font(.paseo(.codeSmall))
                        .foregroundStyle(Palette.ink)
                    // en.ts:1981 devices.tailscale.address
                    Text("On a phone with Tailscale, add a host at this address")
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // en.ts:1992 common.actions.copy
                Text("Copy")
                    .font(.paseo(.footnote, weight: .medium))
                    .foregroundStyle(Palette.secondaryInk)
            }
            // Same horizontal rail as the row above: upstream's `NestedSettingsRows` keeps the
            // card's padding and changes only the vertical density and text size.
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.tailscale.address")
    }

    private func copy() {
        Clipboard.copy(address, toast: toast)
    }
}
#endif
