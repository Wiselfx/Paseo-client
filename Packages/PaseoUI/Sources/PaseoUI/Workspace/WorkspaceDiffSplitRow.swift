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
                    SplitCellView(
                        cell: row.left, gutterWidth: gutterWidth, width: leftWidth, wrap: wrap,
                        isSelected: leftSelected, reviewEnabled: reviewEnabled,
                        selectionActive: selectionActive, onAction: onAction)
                    Rectangle()
                        .fill(Palette.cardBorder)
                        .frame(width: 1)
                        .frame(maxHeight: .infinity)
                    SplitCellView(
                        cell: row.right, gutterWidth: gutterWidth, width: rightWidth, wrap: wrap,
                        isSelected: rightSelected, reviewEnabled: reviewEnabled,
                        selectionActive: selectionActive, onAction: onAction)
                }
            }
        }
    }
}

/// One side of a split pair. Empty sides draw space characters so the row keeps its line height
/// even when the side has no content.
private struct SplitCellView: View {
    let cell: DiffSplitCell?
    let gutterWidth: CGFloat
    /// A fixed width when long lines scroll; nil when the column shares the width and wraps.
    let width: CGFloat?
    let wrap: Bool
    let isSelected: Bool
    let reviewEnabled: Bool
    let selectionActive: Bool
    let onAction: (DiffLineAction, LineAnchor?) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(number)
                .font(.paseo(.codeCaption))
                .foregroundStyle(Palette.tertiaryInk)
                .frame(width: gutterWidth, alignment: .trailing)
                .padding(.trailing, 4)
            Text(sign)
                .font(.paseo(.code))
                .foregroundStyle(DiffRowStyle.signTint(kind))
                .frame(width: 13, alignment: .leading)
            content
                .font(.paseo(.code))
                .lineLimit(wrap ? nil : 1)
                .truncationMode(.tail)
                .frame(maxWidth: wrap ? CGFloat.infinity : nil, alignment: .leading)
                .foregroundStyle(DiffRowStyle.contentTint(kind))
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, 2)
        .frame(width: width, alignment: .leading)
        .frame(
            maxWidth: width == nil ? CGFloat.infinity : nil, maxHeight: .infinity,
            alignment: .topLeading)
        .background(
            isSelected && cell != nil
                ? Palette.warning.opacity(0.16) : DiffRowStyle.rowFill(kind))
        .contentShape(.rect)
        .onTapGesture {
            guard let anchor = cell?.anchor else { return }
            onAction(.tap, anchor)
        }
        .contextMenu {
            if let cell {
                Button("Copy line", systemImage: "doc.on.doc") {
                    Clipboard.copy(cell.text)
                }
                if reviewEnabled, cell.anchor != nil {
                    Divider()
                    Button("Add review comment…", systemImage: "text.bubble") {
                        onAction(.comment, cell.anchor)
                    }
                    if selectionActive {
                        Button("Extend selection to this line", systemImage: "selection.pin.in.out") {
                            onAction(.extendSelection, cell.anchor)
                        }
                        Button("Clear selection", systemImage: "xmark", role: .cancel) {
                            onAction(.clearSelection, cell.anchor)
                        }
                    } else {
                        Button("Select line range…", systemImage: "selection.pin.in.out") {
                            onAction(.startSelection, cell.anchor)
                        }
                    }
                }
            }
        }
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(reviewEnabled && cell?.anchor != nil ? .isButton : [])
        .accessibilityHidden(cell == nil)
    }

    private var kind: DiffModel.RowKind { cell?.kind ?? .context }

    private var sign: String { cell?.sign ?? " " }

    /// A non-breaking space, not an empty string: the row must keep its line height.
    private var number: String {
        guard let cell, !cell.number.isEmpty else { return "\u{00A0}" }
        return cell.number
    }

    private var content: Text {
        DiffLineContent.text(cell?.text ?? "", tokens: cell?.tokens, scheme: colorScheme)
    }

    private var accessibilityLabel: String {
        guard let cell else { return "Empty diff cell" }
        switch cell.kind {
        case .add: return "Added line \(cell.number): \(cell.text)"
        case .remove: return "Removed line \(cell.number): \(cell.text)"
        case .context, .hunkHeader: return "Line \(cell.number): \(cell.text)"
        }
    }
}
#endif
