#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One side-by-side diff pair: the old side and the new side in two columns, or a single
/// full-width row for an embedded hunk header.
///
/// Blank sides keep their height so the columns stay aligned on added and removed lines — the
/// same blank-line fix as upstream's `diff-rendering.ts`.
struct WorkspaceDiffSplitRow: View, Equatable {
    let row: DiffSplitRow
    let gutterWidth: CGFloat
    /// The fixed column width when long lines scroll; nil when the columns share the width and
    /// wrap.
    let leftWidth: CGFloat?
    let rightWidth: CGFloat?
    let wrap: Bool
    let leftSelected: Bool
    let rightSelected: Bool
    let reviewEnabled: Bool
    /// A range selection is in progress, so the menu offers extend/clear instead of select.
    let selectionActive: Bool
    let onAction: (DiffLineAction, LineAnchor?) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.row == rhs.row && lhs.gutterWidth == rhs.gutterWidth
            && lhs.leftWidth == rhs.leftWidth && lhs.rightWidth == rhs.rightWidth
            && lhs.wrap == rhs.wrap && lhs.leftSelected == rhs.leftSelected
            && lhs.rightSelected == rhs.rightSelected && lhs.reviewEnabled == rhs.reviewEnabled
            && lhs.selectionActive == rhs.selectionActive
    }

    var body: some View {
        VStack(spacing: 0) {
            if let header = row.header {
                Text(header)
                    .font(.paseo(.codeSmall))
                    .foregroundStyle(DiffRowStyle.contentTint(.hunkHeader))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 2)
                    .background(DiffRowStyle.rowFill(.hunkHeader))
            } else {
                HStack(alignment: .top, spacing: 0) {
                    WorkspaceDiffSplitCellView(
                        cell: row.left, gutterWidth: gutterWidth, width: leftWidth, wrap: wrap,
                        isSelected: leftSelected, reviewEnabled: reviewEnabled,
                        selectionActive: selectionActive, onAction: onAction)
                    Rectangle()
                        .fill(Palette.cardBorder)
                        .frame(width: 1)
                        .frame(maxHeight: .infinity)
                    WorkspaceDiffSplitCellView(
                        cell: row.right, gutterWidth: gutterWidth, width: rightWidth, wrap: wrap,
                        isSelected: rightSelected, reviewEnabled: reviewEnabled,
                        selectionActive: selectionActive, onAction: onAction)
                }
                // A ScrollView proposes each row an unbounded height, so under that proposal the
                // cells' `maxHeight: .infinity` and the divider's collapse to their ideal size and
                // never see the taller sibling's height. Fixed sizing in the vertical axis makes
                // the pair lock to its tallest side first, then propose that height to both cells
                // and the rule, so the fills and the divider span the whole pair — including when
                // one side wraps more than the other.
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
#endif
