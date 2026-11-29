#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One GitHub alert (CH22): a generated title over the quote body, with a leading bar in the
/// kind's ink on the quote wash. Only the bar, icon and title take the kind ink; the body keeps
/// the normal quote text colour, as upstream's blockquote does. The marker line is already gone
/// from `blocks`.
struct MarkdownAdmonitionView: View {
    let kind: MarkdownAdmonitionKind
    let title: String
    let blocks: [MarkdownBlock]
    /// The admonition's own document path; its children extend it.
    let path: String
    let context: MarkdownRenderContext

    private var theme: ClaudeMarkdownTheme { context.theme }
    private var tint: Color { theme.admonitionTint(kind) }

    var body: some View {
        VStack(alignment: .leading, spacing: theme.blockSpacing) {
            Label {
                Text(title).font(
                    ProseFonts.serif(size: theme.bodySize, relativeTo: .body, weight: .bold))
            } icon: {
                Image(systemName: kind.symbolName).imageScale(.small)
            }
            .foregroundStyle(tint)
            .accessibilityAddTraits(.isHeader)
            MarkdownBlockList(blocks: blocks, path: path, context: context)
                .foregroundStyle(theme.secondary)
        }
        .padding(.horizontal, MarkdownMetrics.quoteHorizontalInset)
        .padding(.vertical, MarkdownMetrics.quoteVerticalInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            theme.quoteWash,
            in: UnevenRoundedRectangle(
                topLeadingRadius: 0, bottomLeadingRadius: 0, bottomTrailingRadius: Radius.sm,
                topTrailingRadius: Radius.sm))
        .overlay(alignment: .leading) {
            Rectangle().fill(tint).frame(width: 3)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("markdown.admonition")
    }
}
#endif
