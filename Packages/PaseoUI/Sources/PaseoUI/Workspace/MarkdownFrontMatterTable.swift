#if canImport(UIKit)
import SwiftUI

/// The front matter table: a muted monospaced key column and the value beside it, sharing one
/// rounded card (upstream `frontMatterTable`).
struct MarkdownFrontMatterTable: View {
    let rows: [MarkdownFrontMatterDocument.Row]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { entry in
                if entry.offset > 0 {
                    Rectangle()
                        .fill(Palette.divider)
                        .frame(height: 1)
                }
                RowLayout {
                    Text(entry.element.key)
                        .font(ProseFonts.mono(size: 14))
                        .foregroundStyle(Palette.secondaryInk)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(.horizontal, Space.md)
                        .padding(.vertical, Space.sm)
                        .background(Palette.chip)
                    Text(entry.element.value)
                        .font(ProseFonts.serif(size: 14))
                        .foregroundStyle(Palette.ink)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(.horizontal, Space.md)
                        .padding(.vertical, Space.sm)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .clipShape(.rect(cornerRadius: Radius.md))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.md)
                .strokeBorder(Palette.cardBorder, lineWidth: 1)
        }
    }

    /// Upstream's key cell is 30% of the table, capped at 180 pt; the value takes the rest. Every
    /// row shares the same two widths, so the key column's wash lines up down the table.
    private struct RowLayout: Layout {
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            guard subviews.count == 2 else { return .zero }
            let idealWidth =
                subviews[0].sizeThatFits(.unspecified).width
                + subviews[1].sizeThatFits(.unspecified).width
            let width = proposal.width ?? idealWidth
            let keyWidth = min(180, width * 0.3)
            let valueWidth = max(0, width - keyWidth)
            let key = subviews[0].sizeThatFits(ProposedViewSize(width: keyWidth, height: nil))
            let value = subviews[1].sizeThatFits(ProposedViewSize(width: valueWidth, height: nil))
            return CGSize(width: width, height: max(key.height, value.height))
        }

        func placeSubviews(
            in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
        ) {
            guard subviews.count == 2 else { return }
            let keyWidth = min(180, bounds.width * 0.3)
            let valueWidth = max(0, bounds.width - keyWidth)
            subviews[0].place(
                at: bounds.origin, anchor: .topLeading,
                proposal: ProposedViewSize(width: keyWidth, height: bounds.height))
            subviews[1].place(
                at: CGPoint(x: bounds.minX + keyWidth, y: bounds.minY), anchor: .topLeading,
                proposal: ProposedViewSize(width: valueWidth, height: bounds.height))
        }
    }
}
#endif
