#if canImport(UIKit)
import SwiftUI

/// A balance or detail line: muted label, value on the trailing edge.
struct UsageInfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: Space.md) {
            Text(label)
                .font(.paseo(.footnote))
                .foregroundStyle(Palette.secondaryInk)
            Spacer(minLength: Space.sm)
            Text(value)
                .monospacedDigit()
                .font(.paseo(.footnote, weight: .medium))
                .foregroundStyle(Palette.ink)
        }
    }
}
#endif
