#if canImport(UIKit)
import SwiftUI

/// A muted label with its value on the trailing edge, inside a connected-client row.
struct ConnectedClientDetailRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: Space.sm) {
            Text(label)
                .font(.paseo(.footnote))
                .foregroundStyle(Palette.secondaryInk)
            Spacer(minLength: Space.sm)
            Text(value)
                .font(.paseo(.footnote))
                .foregroundStyle(Palette.ink)
        }
    }
}
#endif
