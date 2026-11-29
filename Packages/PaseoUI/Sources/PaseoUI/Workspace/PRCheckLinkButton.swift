#if canImport(UIKit)
import SwiftUI

/// A link that sits on a sheet surface rather than a toolbar.
struct PRCheckLinkButton: View {
    let title: String
    let url: URL

    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { openURL(url) } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.right.square")
                    .font(.glyph(.small, weight: .medium))
                Text(title)
                    .font(.paseo(.footnote, weight: .medium))
            }
            .foregroundStyle(Palette.accentInk)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}
#endif
