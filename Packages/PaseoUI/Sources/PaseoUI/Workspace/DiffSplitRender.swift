#if canImport(UIKit)
import Foundation
import PaseoStore

// MARK: - Split diff values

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

/// A split diff row: the old and new cells, or an embedded hunk header spanning both columns.
///
/// Rows pair replacement runs by index (first removed line against first added line) exactly as
/// upstream's `buildSplitDiffRows` does; context rows appear on both sides.
struct DiffSplitRow: Identifiable, Equatable, Sendable {
    let id: Int
    /// A hunk header that is not the section's pinned header, drawn across both columns.
    var header: String? = nil
    let left: DiffSplitCell?
    let right: DiffSplitCell?
}

struct DiffSplitSection: Identifiable, Sendable {
    let hunk: Int
    let header: String
    let rows: [DiffSplitRow]

    var id: Int { hunk }
}
#endif
