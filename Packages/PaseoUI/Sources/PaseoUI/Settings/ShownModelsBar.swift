#if canImport(UIKit)
import SwiftUI

/// How many models pickers show first, and the way back to showing all of them. Always drawn, so
/// the first check does not move the list below.
struct ShownModelsBar: View {
    let count: Int
    let onReset: () -> Void

    var body: some View {
        HStack(spacing: Space.md) {
            Text(count > 0 ? "Shown (\(count))" : "All models shown")
                .font(.paseo(.callout))
                .foregroundStyle(Palette.secondaryInk)
                .monospacedDigit()
            Spacer(minLength: Space.sm)
            Button("Reset") {
                Haptics.light()
                onReset()
            }
            .font(.paseo(.callout, weight: .semibold))
            .foregroundStyle(count > 0 ? Palette.ink : Palette.secondaryInk)
            .frame(minHeight: Metrics.hitSize)
            .contentShape(.rect)
            .buttonStyle(.paseoPress)
            .disabled(count == 0)
            .accessibilityHint("Shows all models in pickers")
            .accessibilityIdentifier("settings.providers.shownModels.reset")
        }
        .padding(.horizontal, Space.lg)
        .frame(minHeight: 52)
    }
}
#endif
