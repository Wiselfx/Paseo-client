#if canImport(UIKit)
import SwiftUI

/// Text that scrolls under the composer dissolves instead of showing sharp around the card: a
/// backdrop that fades in behind the card and runs down through the home-indicator strip. It
/// sits behind the bar, so it follows the composer's growth and the keyboard, and it never
/// takes a touch.
///
/// It stops at the bar's top edge, so transcript lines above the composer stay sharp (an earlier
/// 28 pt lead softened them, which hid the message the user was reading).
///
/// In dark mode the backdrop is the canvas itself, not a material. A system material composites
/// the light transcript text into a grey haze, and the haze still reads brighter than the canvas
/// after a 50 % canvas wash; over Pure black it is more obvious again. An opaque canvas fade
/// cannot read lighter than the chat in either variant. Light keeps the frosted material: the
/// light canvas does not lift it, so the light look is unchanged.
struct ComposerUnderBlur: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(backdrop)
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

    /// Dark and Pure black: the canvas, so the band can never read lighter than the chat. Light:
    /// the system material.
    private var backdrop: AnyShapeStyle {
        if colorScheme == .dark {
            AnyShapeStyle(Palette.background)
        } else {
            AnyShapeStyle(.ultraThinMaterial)
        }
    }
}
#endif
