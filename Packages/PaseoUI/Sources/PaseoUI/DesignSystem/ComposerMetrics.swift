#if canImport(UIKit)
import CoreGraphics
import SwiftUI

/// The composer's shape, measured from Claude's composer (screenshots at 3×, E1 §4).
///
/// Every number the card and its rows draw comes from here, so the draft and the conversation
/// cannot drift apart. The circles are 36 pt inside 44 pt hit areas; the row's frames hang
/// `controlOverhang` into the card's padding so the circles sit 8 pt from the card's edge.
///
/// The controls themselves are one family: `controlSize` painted shape, `hitSize` target,
/// `controlSpacing` between painted shapes, and one glyph size and weight (`iconSize`,
/// `iconWeight`). Upstream's touch toolbar uses the same ladder (`TOOLBAR_DISC_SIZE` 36,
/// `TOOLBAR_CONTROL_HEIGHT` 44, `TOOLBAR_CONTROL_GAP` 0 between frames, every glyph 20 pt at one
/// stroke, `components/ui/control-geometry.ts`), so a control cannot be a different size or weight
/// because it lives in a different state.
enum ComposerMetrics {
    /// The card's margin to the screen edge.
    static let sideInset: CGFloat = 8
    /// The card's top and bottom padding when open.
    static let verticalInset: CGFloat = 8
    /// The draft's one-line pill (a capsule at this height).
    static let pillHeight: CGFloat = 48
    /// The hairline around the card's fill.
    static let hairline: CGFloat = 0.7
    /// The card's shadow in light: black at 6 %, 12 pt blur, 2 pt down.
    static let shadowRadius: CGFloat = 12
    static let shadowY: CGFloat = 2
    /// The field's own inset inside the card's padding: 8 + 6 = 14 pt from the card's edge to
    /// the first glyph (the measured 13–14).
    static let textInsetLeading: CGFloat = 6
    /// 8 + 7 = 15 pt from the card's top to the line box.
    static let textInsetTop: CGFloat = 7
    static let textInsetBottom: CGFloat = 1
    /// The draft's one-line pill centres its text line in the row, where it must share a centre
    /// with the add and mic discs. The card's 7/1 insets would put the line 3 pt below them; the
    /// pill uses symmetric insets instead (same 8 pt total, so the field's height does not move).
    static let pillTextInsetTop: CGFloat = 4
    static let pillTextInsetBottom: CGFloat = 4
    /// Field → controls row: 12 pt of air, one of which is the field's own bottom inset.
    static let fieldRowGap: CGFloat = 11
    /// The visual size of every control in the row.
    static let controlSize: CGFloat = 36
    /// The touch target around it.
    static let hitSize: CGFloat = 44
    /// The row's 44 pt frames hang this far into the card's padding.
    static let controlOverhang: CGFloat = (hitSize - controlSize) / 2
    /// The gap between two controls' painted shapes (the 36 pt discs and the chip capsules).
    static let controlSpacing: CGFloat = 8
    /// The laid-out gap between their touch frames. Each disc already sits `controlOverhang` in
    /// from its frame, and a chip carries the same inset around its capsule, so at zero the 44 pt
    /// frames touch exactly and the painted shapes stay `controlSpacing` apart. Upstream's touch
    /// toolbar lays out the same way (`TOOLBAR_CONTROL_GAP` is 0).
    static let controlFrameSpacing: CGFloat = controlSpacing - 2 * controlOverhang
    /// The model and fast-mode chips' horizontal padding inside the capsule.
    static let chipPadding: CGFloat = 14
    /// Every glyph inside the card: one size, one weight, in every state. 20 pt is upstream's
    /// touch toolbar glyph and matches the field's 17 pt body text beside a 36 pt disc (the same
    /// ratio as SF Symbols' optical sizing).
    static let iconSize: GlyphSize = .large
    static let iconWeight: Font.Weight = .medium
    /// The smaller actions in a secondary row (the queue's edit/send). Same weight as the row.
    static let secondaryIconSize: GlyphSize = .small
    static let secondaryIconWeight: Font.Weight = .medium
    /// The one label face on both chips (the fast chip used to be 13 pt semibold against the
    /// model chip's 15 pt regular).
    static let chipTextRole: TextRole = .callout
    /// A chip's paired glyph. The provider's brand mark is a shape, not a glyph; it stays 16.
    static let chipIconSize: GlyphSize = .large
    /// The waveform's tallest bar, in the dictation overlay and the voice bar.
    static let waveformHeight: CGFloat = 28
    static let waveformBarWidth: CGFloat = 3
    static let waveformBarGap: CGFloat = 2

    // MARK: The context meter (H3 §1)

    /// The ring inside the meter's 36 pt slot. 20 pt is the painted height of the row's glyphs,
    /// and 2 pt matches their stroke weight, so the meter reads as one of the controls rather
    /// than a different family. (Upstream: `TOOLBAR_RINGS` touch is 18 pt at 2 px.)
    static let meterRingSize: CGFloat = 20
    static let meterRingLineWidth: CGFloat = 2

    // MARK: The corner expand control (H3 §2)

    /// The visual circle in the card's top-trailing corner. 28 pt, not the row's 36: it is a
    /// convenience, not an action, and every point it takes comes out of the text column while it
    /// is shown. A 44 pt hit frame with a 28 pt circle keeps the circle
    /// `(hitSize − expandSize) / 2 = 8` pt from the card's edges, the same 8 pt the row's circles
    /// keep (E1 §4).
    static let expandSize: CGFloat = 28
    /// The expand control appears at this many **laid-out** draft lines
    /// (`ComposerUITextView.visualLineCount`: the field's own text layout, so Dynamic Type, a wider
    /// window and proportional glyphs all count correctly; 5 is the threshold M8b used) …
    static let expandShowLines = 5
    /// … and only leaves below this one. One line of dead band: the control's own reserve narrows
    /// the text column, and a re-wrap at the threshold must not make it flicker. A narrower column
    /// can only add lines (so appearing cannot fall to this threshold) and a wider one can only
    /// remove them (so disappearing cannot climb back above `expandShowLines`) (H3 §2).
    static let expandHideLines = expandShowLines - 1
}
#endif
