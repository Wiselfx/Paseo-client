#if canImport(UIKit)
import SwiftUI

/// Draws a prompt body at its natural height and clips it to the height it is offered, fading the
/// last `fadeHeight` points only while it is clipped.
///
/// The body is laid out at its natural size and drawn past the bounds; the caller's `.clipped()`
/// cuts it where the caller capped it. Measuring and clipping happen in the same layout pass, so a
/// cell can be sized for a capped prompt without a second pass (upstream measures the uncapped body
/// in `useLayoutEffect`, #8089, #9302).
///
/// The fade is a `destinationOut` gradient over the body itself. Painting the bubble's colour over
/// the text only hides it where that colour is opaque: Claude dark's bubble is 6 % white over the
/// transcript, so a painted fade veils the text instead of hiding it. Erasing the body reveals
/// whatever the bubble background composites to, in every theme.
struct PromptBodyLayout: Layout {
    /// How much of the visible body the fade covers.
    var fadeHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let body = subviews.first else { return .zero }
        // The natural height, measured without the cap. The widened proposal (no height) is what
        // lets the body tell its full height even when the caller's proposal is the capped one.
        let natural = body.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        guard let height = proposal.height, height.isFinite, height >= 1 else {
            return natural
        }
        return CGSize(width: natural.width, height: min(natural.height, height))
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        guard subviews.count >= 2 else { return }
        let natural = subviews[0].sizeThatFits(
            ProposedViewSize(width: bounds.width, height: nil))
        // Natural size: the enclosing `.clipped()` cuts it at the bounds.
        subviews[0].place(
            at: bounds.origin, anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: nil))
        if natural.height > bounds.height + 0.5 {
            subviews[1].place(
                at: CGPoint(x: bounds.minX, y: bounds.maxY - fadeHeight), anchor: .topLeading,
                proposal: ProposedViewSize(width: bounds.width, height: fadeHeight))
        } else {
            // Nothing is clipped: put the fade at no size so it paints nothing.
            subviews[1].place(at: bounds.origin, anchor: .topLeading, proposal: .zero)
        }
    }
}
#endif
