#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One discovered model as a checkbox: checking it lists the model first in pickers. Mirrors
/// `DiscoveredModelRow`'s content, with a check circle in place of the trailing spacer.
struct ShownModelRow: View {
    let model: AgentModelDefinition
    let isChecked: Bool
    let toggle: () -> Void

    var body: some View {
        Button {
            Haptics.selection()
            toggle()
        } label: {
            HStack(spacing: Space.md) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(model.label)
                            .font(.paseo(.body))
                            .foregroundStyle(unavailable ? Palette.secondaryInk : Palette.ink)
                            .lineLimit(1)
                        if model.isDefault == true {
                            Text("Default")
                                .font(.paseo(.caption2, weight: .semibold))
                                .foregroundStyle(Palette.secondaryInk)
                                .padding(.horizontal, Space.sm)
                                .padding(.vertical, 5)
                                .background(Palette.chip, in: .capsule)
                        }
                        if unavailable {
                            Text("Unavailable")
                                .font(.paseo(.caption2, weight: .semibold))
                                .foregroundStyle(Palette.failureInk)
                                .padding(.horizontal, Space.sm)
                                .padding(.vertical, 5)
                                .background(Palette.chip, in: .capsule)
                        }
                    }
                    Text(model.id)
                        .font(.paseo(.codeSmall))
                        .foregroundStyle(Palette.secondaryInk)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: Space.sm)
                Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                    .font(.glyph(.regular, weight: .semibold))
                    .foregroundStyle(isChecked ? Palette.selection : Palette.tertiaryInk)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Space.lg)
            .frame(minHeight: 52)
            .contentShape(.rect)
        }
        .buttonStyle(.paseoRow)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChecked ? .isSelected : [])
        .accessibilityValue(isChecked ? "Checked" : "Unchecked")
        .accessibilityIdentifier("settings.providers.shownModel.\(model.id)")
    }

    private var unavailable: Bool { model.isSelectable == false }
}
#endif
