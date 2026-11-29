#if canImport(UIKit)
import SwiftUI

/// One reorderable row of Settings → Sidebar: glyph and name, then move up, move down and the
/// visibility switch. `ListRow` carries one trailing accessory, so the two buttons and the
/// switch share a row here.
struct SidebarNavSettingsRow: View {
    let item: SidebarNavItem
    let isFirst: Bool
    let isLast: Bool
    @Binding var isVisible: Bool
    let onMove: (Int) -> Void

    var body: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: item.systemImage)
                .font(.glyph(.regular, weight: .light))
                .foregroundStyle(Palette.tertiaryInk)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(item.title)
                .font(.paseo(.body))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
            Spacer(minLength: Space.sm)
            HStack(spacing: Space.xs) {
                moveButton(
                    "arrow.up",
                    label: "Move \(item.title) up",
                    identifier: "settings.sidebar.\(item.section.rawValue).moveUp.\(item.rawValue)",
                    offset: -1,
                    isDisabled: isFirst
                )
                moveButton(
                    "arrow.down",
                    label: "Move \(item.title) down",
                    identifier: "settings.sidebar.\(item.section.rawValue).moveDown.\(item.rawValue)",
                    offset: 1,
                    isDisabled: isLast
                )
            }
            Toggle("", isOn: $isVisible)
                .labelsHidden()
                .tint(Palette.toggleTint)
                .accessibilityLabel(item.title)
                .accessibilityIdentifier(item.toggleIdentifier)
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
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.35 : 1)
        .accessibilityIdentifier(identifier)
    }
}
#endif
