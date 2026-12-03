#if canImport(UIKit)
import SwiftUI

/// The composer's staged-switch line: "Switching to {provider} on next message" while the agent
/// is idle, "Will switch to {provider} after this turn" while it runs (the switch is queued behind
/// the running turn). Picking the live provider again, or tapping cancel, clears the draft.
///
/// Upstream `en.ts` `composer.providerSwitch.*` (5f453a2f74).
struct ProviderSwitchStaging: View {
    let providerLabel: String
    let isRunning: Bool
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "arrow.left.arrow.right")
                .font(.glyph(.small, weight: .regular))
                .accessibilityHidden(true)
            Text(Self.label(providerLabel: providerLabel, isRunning: isRunning))
                .font(.paseo(.footnote))
                .lineLimit(2)
            Spacer(minLength: 0)
            Button("Cancel provider switch", systemImage: "xmark", action: onCancel)
                .labelStyle(.iconOnly)
                .font(.glyph(.small, weight: .semibold))
                .foregroundStyle(Palette.secondaryInk)
                // The glyph alone is a tiny target; give the button the full 44 pt hit area.
                .frame(minWidth: Metrics.hitSize, minHeight: Metrics.hitSize)
                .contentShape(.rect)
        }
        .foregroundStyle(Palette.secondaryInk)
        .padding(.vertical, Space.xs)
        .padding(.horizontal, Space.sm)
        .background(Palette.chip, in: .rect(cornerRadius: Radius.sm))
        .accessibilityElement(children: .contain)
    }

    /// The exact user-visible copy, verbatim from upstream's English resources.
    nonisolated static func label(providerLabel: String, isRunning: Bool) -> String {
        if isRunning {
            return "Will switch to \(providerLabel) after this turn"
        }
        return "Switching to \(providerLabel) on next message"
    }
}
#endif
