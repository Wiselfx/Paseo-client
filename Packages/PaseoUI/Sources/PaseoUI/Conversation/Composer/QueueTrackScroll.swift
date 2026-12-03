#if canImport(UIKit)
import SwiftUI

/// The queue above the composer, sized to its rows until it reaches `cap`.
///
/// A bare `ScrollView` is greedy in its scroll axis: even one row reserves the whole cap and
/// leaves the rest empty above the input. A `frame(maxHeight:)` alone does not fix that inside a
/// `VStack`, which can still hand the flexible frame the whole cap. So the rows are measured and
/// the scroll view gets exactly `min(contentHeight, cap)`: a short queue takes its content height,
/// a longer one scrolls at the cap.
///
/// Upstream 6fffbb8c18 `packages/app/src/composer/queue/track.tsx` (`QUEUE_MAX_HEIGHT` /
/// `..._COMPACT`).
struct QueueTrackScroll<Content: View>: View {
    let cap: CGFloat
    @ViewBuilder let content: Content

    /// One point until the first measurement lands, so the scroll view has a viewport and lays
    /// its content out to be measured.
    @State private var contentHeight: CGFloat = 1

    var body: some View {
        ScrollView {
            content
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height in
                    if height != contentHeight { contentHeight = height }
                }
        }
        .scrollIndicators(.visible)
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(contentHeight, cap))
    }
}
#endif
