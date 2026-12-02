#if canImport(UIKit)
import SwiftUI

/// The queue above the composer, sized to its rows until it reaches `cap`.
///
/// A bare `ScrollView` is greedy in its scroll axis: even one row reserves the whole cap and
/// leaves the rest empty above the input. `ViewThatFits` draws the rows at their content height
/// while they fit; only a queue taller than `cap` scrolls. The outer frame clamps the proposal to
/// `cap`, so the fit is judged against the cap rather than the room the composer happens to offer.
///
/// Upstream 6fffbb8c18 `packages/app/src/composer/queue/track.tsx` (`QUEUE_MAX_HEIGHT` /
/// `..._COMPACT`).
struct QueueTrackScroll<Content: View>: View {
    let cap: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView {
                content
            }
            .scrollIndicators(.visible)
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxHeight: cap)
    }
}
#endif
