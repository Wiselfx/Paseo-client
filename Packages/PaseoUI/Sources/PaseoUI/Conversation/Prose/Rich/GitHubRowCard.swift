#if canImport(UIKit)
import SwiftUI

/// The GitHub row card: `PaseoRowCard`'s layout with a one-line title, so the forge lookup
/// changes text and never the row's height.
struct GitHubRowCard<Accessory: View>: View {
    let glyph: String
    let title: String
    let meta: String
    let accessory: Accessory

    var body: some View {
        PaseoCard(content:
            HStack(spacing: Space.sm) {
                Image(systemName: glyph)
                    .font(.glyph(.regular, weight: .medium))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(minWidth: Metrics.hitSize - Space.md, alignment: .center)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.paseo(.callout))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    Text(meta)
                        .font(.paseo(.caption))
                        .foregroundStyle(Palette.secondaryInk)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                accessory
            }
            .frame(minHeight: Metrics.rowCardMinHeight - Space.md * 2)
        )
    }
}
#endif
