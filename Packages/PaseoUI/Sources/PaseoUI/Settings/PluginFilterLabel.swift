#if canImport(UIKit)
import SwiftUI

/// A filter's trigger: "Category: All categories" with a disclosure glyph. Reaches the 44 pt
/// minimum hit target even though its footnote text is shorter.
struct PluginFilterLabel: View {
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: Space.xs) {
            Text("\(title): \(value)")
                .font(.paseo(.footnote, weight: .medium))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.glyph(.small, weight: .semibold))
                .foregroundStyle(Palette.secondaryInk)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, Space.md)
        .frame(minHeight: Metrics.hitSize)
        .background(Palette.chip, in: .capsule)
        .contentShape(.capsule)
    }
}
#endif
