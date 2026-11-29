#if canImport(UIKit)
import SwiftUI

/// Text that scrolls under the composer dissolves instead of showing sharp around the card: a
/// material that fades in behind the card and runs down through the home-indicator strip. It
/// sits behind the bar, so it follows the composer's growth and the keyboard, and it never
/// takes a touch.
///
/// It stops at the bar's top edge: transcript lines above the composer stay sharp (an earlier
/// 28 pt lead softened them, which hid the message the user was reading). In dark mode the
/// material reads brighter than the canvas, so a canvas wash pulls it back towards the theme
/// instead of leaving a grey band under the card.
struct ComposerUnderBlur: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(.ultraThinMaterial)
            // Re-tint the material to the canvas in dark mode (the light material is already
            // close to the canvas). Clear in light, so the light look is unchanged.
            .overlay {
                Rectangle()
                    .fill(Palette.background.opacity(colorScheme == .dark ? 0.5 : 0))
            }
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black.opacity(0.7), location: 0.35),
                        .init(color: .black, location: 0.7),
                    ],
                    startPoint: .top, endPoint: .bottom)
            }
            .ignoresSafeArea(.container, edges: .bottom)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
#endif
