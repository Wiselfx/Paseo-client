#if canImport(UIKit)
import SwiftUI

/// The composer's control chrome, in one place.
///
/// Every button in the card is a painted shape inside a touch frame, and every one of them is the
/// same shape and the same frame: a 36 pt disc (or capsule) inside a 44 pt target. Keeping the
/// frame here, rather than in each button, is what stops the send circle, the mic, the add menu
/// and the dictation actions from drifting apart one state at a time.
extension View {
    /// A disc control: a `controlSize` circle in a `hitSize` touch frame. `fill` is `.clear` for a
    /// control that paints itself (the primary's state circle, the context ring).
    func composerDisc(id: String, fill: Color) -> some View {
        self
            .frame(width: ComposerMetrics.controlSize, height: ComposerMetrics.controlSize)
            .composerControlProbe("\(id).visual")
            .background(fill, in: .circle)
            .frame(width: ComposerMetrics.hitSize, height: ComposerMetrics.hitSize)
            .contentShape(.rect)
            .composerControlProbe("\(id).hit")
    }

    /// The card's corner control: a smaller painted circle that still keeps the full touch target.
    func composerCornerDisc(id: String, fill: Color) -> some View {
        self
            .frame(width: ComposerMetrics.expandSize, height: ComposerMetrics.expandSize)
            .composerControlProbe("\(id).visual")
            .background(fill, in: .circle)
            .frame(width: ComposerMetrics.hitSize, height: ComposerMetrics.hitSize)
            .contentShape(.rect)
            .composerControlProbe("\(id).hit")
    }

    /// A chip: a `controlSize` capsule with `chipPadding` inside it, and the same
    /// `controlOverhang` of touch frame around the capsule every disc carries. The horizontal
    /// inset is what makes a chip's painted edge and a disc's painted edge share one gap rhythm:
    /// without it a chip would sit flush with its frame while the disc sat 4 pt in.
    func composerChip(id: String) -> some View {
        self
            .frame(minHeight: ComposerMetrics.controlSize)
            .composerControlProbe("\(id).visual")
            .background(Palette.chip, in: .capsule)
            .padding(.horizontal, ComposerMetrics.controlOverhang)
            .frame(minHeight: ComposerMetrics.hitSize)
            .contentShape(.rect)
            .composerControlProbe("\(id).hit")
    }
}

extension Font {
    /// The glyph every control in the card uses. One size, one weight, every state.
    static var composerControl: Font {
        .glyph(ComposerMetrics.iconSize, weight: ComposerMetrics.iconWeight)
    }

    /// The glyph for the smaller actions in a secondary row, such as the queue's edit and send.
    static var composerSecondaryControl: Font {
        .glyph(ComposerMetrics.secondaryIconSize, weight: ComposerMetrics.secondaryIconWeight)
    }
}
#endif
