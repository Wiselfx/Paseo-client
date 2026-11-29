#if canImport(UIKit)
import Foundation
import PaseoStore

/// One side of a split diff pair: a single line number, the sign and the line.
///
/// A blank side of a pair (an added line has no old side) is `nil`, and the row keeps the
/// column height so the two sides stay aligned — upstream's blank-line fix
/// (`packages/app/src/utils/diff-rendering.ts`).
struct DiffSplitCell: Equatable, Sendable {
    let number: String
    let sign: String
    let kind: DiffModel.RowKind
    let text: String
    /// Where a review comment anchors; the old side for context rows uses the old number.
    var anchor: LineAnchor? = nil
    /// Syntax token runs from the host's highlighter, when it coloured this line.
    var tokens: [DiffHighlightToken]? = nil
}
#endif
