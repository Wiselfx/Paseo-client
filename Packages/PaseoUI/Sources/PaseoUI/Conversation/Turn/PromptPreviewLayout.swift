#if canImport(UIKit)
import SwiftUI

/// Lays out a prompt bubble and its "Show more"/"Show less" control in one pass.
///
/// The control's presence and the bubble's capped height are decided from the bubble's natural
/// height inside `sizeThatFits` and `placeSubviews`, so the hosting cell is sized with the control
/// already in it: a long prompt paints collapsed, faded and with its control on the first frame,
/// and its cell does not grow a frame later (upstream #9302 works around the same with
/// `useLayoutEffect`).
struct PromptPreviewLayout: Layout {
    /// The reader has collapsed the prompt, so the bubble is capped at `cap`.
    var collapsed: Bool
    /// The collapsed bubble height, including the bubble's vertical padding.
    var cap: CGFloat
    /// The gap between the bubble and its control.
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count >= 2 else { return .zero }
        let bubble = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        let overflowing = bubble.height > cap + 0.5
        let toggle = subviews[1].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        let height = (collapsed ? min(bubble.height, cap) : bubble.height)
            + (overflowing ? spacing + toggle.height : 0)
        return CGSize(width: max(bubble.width, overflowing ? toggle.width : 0), height: height)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        guard subviews.count >= 2 else { return }
        // Measured with the same width the sizing pass used, so `overflowing` cannot disagree
        // between the size and the placement.
        let width = proposal.width ?? bounds.width
        let bubble = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
        let overflowing = bubble.height > cap + 0.5
        let bubbleHeight = collapsed ? min(bubble.height, cap) : bubble.height
        // Capped, the bubble is offered the cap; the body layout clips itself to it. Open, it is
        // offered no height so it keeps the natural height it was measured at.
        subviews[0].place(
            at: bounds.origin, anchor: .topLeading,
            proposal: ProposedViewSize(width: bubble.width, height: collapsed ? bubbleHeight : nil))
        // The control is drawn only for a prompt that overflows. When it is not, it is placed
        // outside the bounds the caller clips to, so it neither paints nor takes taps.
        let toggleY = overflowing ? bounds.minY + bubbleHeight + spacing : bounds.maxY + 10_000
        subviews[1].place(
            at: CGPoint(x: bounds.minX, y: toggleY), anchor: .topLeading,
            proposal: ProposedViewSize(width: width, height: nil))
    }
}
#endif
