#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// A media tile's art: the reserved square, the thumbnail or the kind glyph, and the play badge.
/// Split out of `MediaSheetTile` so the row struct stays about state and interaction. The square
/// is the layout and the image is an overlay, so a `.fill` thumbnail wider than the square is
/// clipped instead of widening the tile past its column.
struct MediaTileArt: View {
    let thumb: UIImage?
    let kind: ConversationMediaItem.Kind
    let showsPlayBadge: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Rectangle()
            .fill(Palette.codeSurface)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let thumb {
                    Image(uiImage: thumb)
                        .resizable()
                        .scaledToFill()
                        // Pixels arriving are a fade, never a reflow: the square is already drawn.
                        .transition(.opacity)
                } else {
                    Image(systemName: kind.glyphName)
                        .font(.glyph(.large, weight: .light))
                        .foregroundStyle(Palette.secondaryInk)
                }
            }
            .animation(Motion.fade.resolved(reduceMotion: reduceMotion), value: thumb != nil)
            .clipShape(.rect(cornerRadius: Radius.md))
            .overlay {
                if showsPlayBadge {
                    Image(systemName: "play.circle.fill")
                        .font(.glyph(.large, weight: .regular))
                        .foregroundStyle(.white)
                        .shadow(radius: 2)
                }
            }
    }
}
#endif
