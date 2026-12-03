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
    /// The glyph every control in the card uses. One size, one weight, every state. Icons inside
    /// a fixed 36 pt disc do not scale with Dynamic Type: the disc and its 44 pt target cannot
    /// grow, so a scaled glyph would outgrow its circle and collide with its neighbour. Text
    /// still scales; only icons in fixed controls are fixed. (Apple's toolbar icons behave the
    /// same way.)
    static var composerControl: Font {
        .composerFixedGlyph(ComposerMetrics.iconSize, weight: ComposerMetrics.iconWeight)
    }

    /// The glyph for the smaller actions in a secondary row, such as the queue's edit and send.
    static var composerSecondaryControl: Font {
        .composerFixedGlyph(
            ComposerMetrics.secondaryIconSize, weight: ComposerMetrics.secondaryIconWeight)
    }

    /// A glyph at a fixed point size, for an icon inside a control whose frame cannot grow with
    /// Dynamic Type. Text never uses this. Named for the composer because `Typography`'s shared
    /// `fixedGlyph` lands in the same wave; this file keeps the composer building without it.
    static func composerFixedGlyph(
        _ size: GlyphSize, weight: Font.Weight = .regular
    ) -> Font {
        .system(size: size.size, weight: weight)
    }
}
#endif
