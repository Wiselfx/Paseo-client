#if canImport(UIKit)
import SwiftUI

/// A short fade from the page colour to clear over the status bar, so the clock never sits on
/// running text. It ends just above the header buttons; the chat keeps the rest of the screen.
struct ChatStatusBarFade: View {
    var body: some View {
        LinearGradient(
            stops: [
                .init(color: Palette.background, location: 0),
                .init(color: Palette.background, location: 0.55),
                .init(color: Palette.background.opacity(0), location: 1),
            ],
            startPoint: .top, endPoint: .bottom
        )
        .frame(height: 72)
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
#endif
