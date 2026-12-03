#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The line under a full-size YouTube card: the oEmbed title when known, the channel (or the
/// domain fallback), in a reserved block. The strip is never empty and never changes height on
/// play: the block reserves one title line plus the caption line from the first frame, and only
/// a second title line adds height. The card fetches the title and hands in whatever it has.
struct YouTubeTitleStrip: View {
    let title: String?
    let channel: String?
    let id: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs / 2) {
            if let title {
                Text(title)
                    .font(.paseo(.callout))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
                    .frame(minHeight: RichMetrics.youTubeTitleLineMinHeight, alignment: .leading)
            }
            // The channel when known, the domain while oEmbed loads or when it fails: the strip
            // is never a bare spacer, so it never grows in from nothing.
            HStack(spacing: Space.sm) {
                Image(systemName: "play")
                    .font(.glyph(.small, weight: .medium))
                    .foregroundStyle(Palette.secondaryInk)
                    .accessibilityHidden(true)
                Text(caption)
                    .font(.paseo(.caption))
                    .foregroundStyle(Palette.secondaryInk)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .frame(minHeight: RichMetrics.youTubeTextBlockMinHeight, alignment: .leading)
        .padding(.horizontal, Space.xs)
    }

    /// The channel, or the domain of the watch URL until the title lands.
    private var caption: String {
        if let channel, !channel.isEmpty { return channel }
        return RichContentDetector.domain(for: RichContentDetector.youTubeWatchURL(id: id))
    }
}
#endif
