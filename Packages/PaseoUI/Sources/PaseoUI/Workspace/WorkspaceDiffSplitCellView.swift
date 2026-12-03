#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One side of a split pair. Empty sides draw space characters so the row keeps its line height
/// even when the side has no content.
struct WorkspaceDiffSplitCellView: View {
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
    /// Matches `WorkspaceDiffLineRow`: the sign column follows the code ramp.
    @ScaledMetric(relativeTo: .footnote) private var signWidth: CGFloat = 13

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(number)
                .font(.paseo(.codeCaption))
                .foregroundStyle(Palette.tertiaryInk)
                .frame(width: gutterWidth, alignment: .trailing)
                .padding(.trailing, Space.xs)
            Text(sign)
                .font(.paseo(.code))
                .foregroundStyle(DiffRowStyle.signTint(kind))
                .frame(width: signWidth, alignment: .leading)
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
        .accessibilityAction(.default) {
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
