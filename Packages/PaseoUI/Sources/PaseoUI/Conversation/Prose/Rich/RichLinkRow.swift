#if canImport(UIKit)
import SwiftUI
import UIKit

/// The link card's one fixed row (DESIGN.md §10: a row's height is decided before data): a
/// 44 pt leading well — the OG thumbnail, else the site icon, else the link glyph — a one-line
/// callout title and a one-line caption URL. Every state reserves the same well, so metadata
/// landing or pixels arriving never change the row's height and never move the transcript.
struct RichLinkRow: View {
    /// The OG image, thumbnailed to the well's pixels. Nil until it lands.
    let thumbnail: UIImage?
    /// The page's site icon. Nil until it lands.
    let icon: UIImage?
    let title: String
    let meta: String

    var body: some View {
        HStack(spacing: Space.md) {
            well
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.paseo(.callout))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(meta)
                    .font(.paseo(.caption))
                    .foregroundStyle(Palette.secondaryInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: RichMetrics.mediaWellSize)
    }

    @ViewBuilder private var well: some View {
        if let thumbnail {
            Image(uiImage: thumbnail)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: RichMetrics.mediaWellSize, height: RichMetrics.mediaWellSize)
                .clipShape(.rect(cornerRadius: Radius.sm, style: .continuous))
                .accessibilityHidden(true)
        } else if let icon {
            Image(uiImage: icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(
                    width: RichMetrics.mediaWellSize - Space.sm,
                    height: RichMetrics.mediaWellSize - Space.sm)
                .frame(width: RichMetrics.mediaWellSize, height: RichMetrics.mediaWellSize)
                .background(
                    Palette.codeSurface, in: .rect(cornerRadius: Radius.sm, style: .continuous))
                .accessibilityHidden(true)
        } else {
            Image(systemName: "link")
                .font(.glyph(.regular, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
                .frame(width: RichMetrics.mediaWellSize, height: RichMetrics.mediaWellSize)
                .background(
                    Palette.codeSurface, in: .rect(cornerRadius: Radius.sm, style: .continuous))
                .accessibilityHidden(true)
        }
    }
}
#endif
