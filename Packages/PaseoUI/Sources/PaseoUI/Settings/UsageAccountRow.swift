#if canImport(UIKit)
import SwiftUI

/// One account on Settings → Host → Usage: its name, move up and down, and the switch that turns
/// its card and its sidebar windows off. `ListRow` carries one trailing accessory, so the two
/// buttons and the switch share a row here, as Settings → Sidebar's reorderable rows do.
struct UsageAccountRow: View {
    let title: String
    let isFirst: Bool
    let isLast: Bool
    /// The card is off and the host's own hint says why (a source whose providers are inactive):
    /// upstream's "Provider inactive" sublabel (Upstream: `options.tsx` `UsageSourceMenuItem`,
    /// `en.ts:2400`).
    let isInactive: Bool
    @Binding var isOn: Bool
    let onMove: (Int) -> Void
    /// Stable row identity for the move and switch controls.
    let identifier: String

    var body: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "chart.bar")
                .font(.glyph(.regular, weight: .light))
                .foregroundStyle(Palette.tertiaryInk)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.paseo(.body))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                if isInactive {
                    Text("Provider inactive")
                        .font(.paseo(.caption))
                        .foregroundStyle(Palette.secondaryInk)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: Space.sm)
            HStack(spacing: Space.xs) {
                moveButton(
                    "arrow.up",
                    label: "Move \(title) up",
                    identifier: "settings.usage.account.moveUp.\(identifier)",
                    offset: -1,
                    isDisabled: isFirst)
                moveButton(
                    "arrow.down",
                    label: "Move \(title) down",
                    identifier: "settings.usage.account.moveDown.\(identifier)",
                    offset: 1,
                    isDisabled: isLast)
            }
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .tint(Palette.toggleTint)
                .accessibilityLabel("Show \(title)")
                .accessibilityIdentifier("settings.usage.account.show.\(identifier)")
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .frame(minHeight: 44)
    }

    private func moveButton(
        _ systemImage: String,
        label: String,
        identifier: String,
        offset: Int,
        isDisabled: Bool
    ) -> some View {
        Button(label, systemImage: systemImage) {
            onMove(offset)
        }
        .labelStyle(.iconOnly)
        .font(.glyph(.small, weight: .semibold))
        .foregroundStyle(Palette.tertiaryInk)
        .frame(width: 44, height: 44)
        .contentShape(.rect)
        .buttonStyle(.paseoPress)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.4 : 1)
        .accessibilityIdentifier(identifier)
    }
}
#endif
