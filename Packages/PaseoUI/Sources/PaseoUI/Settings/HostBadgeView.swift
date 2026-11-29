#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The host badge as a sidebar meta line draws it: the device glyph and, when configured, the
/// host name, both in the host's identity colour. Upstream `HostBadge`
/// (`hosts/host-badge.tsx`).
///
/// It is a view on its own so the Appearance preview draws the same thing the sidebar will,
/// instead of a restyled copy that can drift.
struct HostBadgeView: View {
    let label: String
    let color: HostColor
    let icon: HostIcon
    let showLabel: Bool

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: Space.xs) {
            HostIconGlyph(icon: icon, color: color, size: .small)
            if showLabel {
                Text(label)
                    .font(.paseo(.caption))
                    .foregroundStyle(color.hostForeground(scheme: scheme))
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
    }
}
#endif
