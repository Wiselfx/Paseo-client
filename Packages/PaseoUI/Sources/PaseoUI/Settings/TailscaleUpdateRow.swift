#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// A host older than v0.16.0: the switch is drawn disabled and the row offers the update page,
/// matching upstream's `features.tailscale !== true` branch (`tailscale-row.tsx`).
struct TailscaleUpdateRow: View {
    @Environment(\.openURL) private var openURL

    private static let updateDocsURL = "https://paseo.sh/docs/updates"

    var body: some View {
        HStack(alignment: .center, spacing: Space.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Tailscale")
                    .font(.paseo(.body))
                    .foregroundStyle(Palette.ink)
                // en.ts:1979 devices.tailscale.update
                Text("Update this host to use Tailscale")
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                // en.ts:1980 updateDocs
                Button("How to update", action: openUpdateDocs)
                    .font(.paseo(.footnote, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.tailscale.updateDocs")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: Space.sm)
            Toggle("Tailscale", isOn: .constant(false))
                .labelsHidden()
                .disabled(true)
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .frame(minHeight: 44)
    }

    private func openUpdateDocs() {
        if let url = URL(string: Self.updateDocsURL) { openURL(url) }
    }
}
#endif
