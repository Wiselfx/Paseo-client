#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Renders one block. A named view per block kind (P5-B): type erasure hides the block type
/// from SwiftUI's diff engine, so every prose re-render rebuilt the whole block subtree. The
/// concrete type per branch lets unchanged blocks be skipped.
struct MarkdownBlockView: View, Equatable {
    let block: MarkdownBlock
    /// The block's document-unique path (`String.markdownChild`): nested tables are told apart by it.
    let path: String
    let context: MarkdownRenderContext

    @Environment(\.richActions) private var richActions
    @Environment(\.toast) private var toast
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.legibilityWeight) private var legibilityWeight
    @Environment(\.proseLinkRenderer) private var linkRenderer

    private var theme: ClaudeMarkdownTheme { context.theme }

    /// Equal inputs skip `body`: every reveal tick re-runs the block stack and only the open
    /// block changed, so settled blocks (and their `Text` trees) are rebuilt once, not 30 times a
    /// second. The closures are stable host methods, not part of equality, like
    /// `ClaudeMarkdownView` (R-2). Environment reads still invalidate normally.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.block == rhs.block, lhs.path == rhs.path else { return false }
        guard lhs.context.isStreaming == rhs.context.isStreaming else { return false }
        guard lhs.context.theme == rhs.context.theme else { return false }
        return lhs.context.tableVersions[lhs.path] == rhs.context.tableVersions[rhs.path]
    }

    var body: some View {
        // Captured by value so the copy closure is sendable; the view itself is not.
        let richActions = self.richActions
        let toast = self.toast
        let copyLink: @MainActor @Sendable (String) -> Void = { destination in
            copyMarkdownLink(destination, richActions: richActions, toast: toast)
        }
        switch block {
        case .paragraph(let content):
            if content.count == 1, case .image(let image) = content[0],
                let imageContent = context.imageContent
            {
                imageContent(image)
            } else if content.containsWebLink, content.soleLinkTarget == nil,
                linkRenderer == .automatic
            {
                // A link among other text: `Text` cannot say which link a press landed on, so
                // the paragraph goes through the text view whose text-item menu can (CH30).
                MarkdownLinkedText(
                    content: content, theme: theme,
                    isDark: colorScheme == .dark, typeSize: dynamicTypeSize,
                    legibilityWeight: legibilityWeight,
                    onAction: context.onAction, onCopy: copyLink)
                    .equatable()
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                MarkdownInlineText(content: content, theme: theme)
                    .equatable()
                    .markdownLinkMenu(
                        content.soleLinkTarget, onOpen: { context.onAction(.openLink($0)) })
            }
        case .heading(let level, let content):
            let font =
                theme.headingFonts.isEmpty
                ? ProseFonts.serif(size: theme.bodySize, relativeTo: .headline, weight: .semibold)
                : theme.headingFonts[min(max(level - 1, 0), theme.headingFonts.count - 1)]
            if content.containsWebLink, content.soleLinkTarget == nil,
                linkRenderer == .automatic
            {
                MarkdownLinkedText(
                    content: content, theme: theme, font: font,
                    isDark: colorScheme == .dark, typeSize: dynamicTypeSize,
                    legibilityWeight: legibilityWeight,
                    onAction: context.onAction, onCopy: copyLink)
                    .equatable()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHeading(headingLevel(level))
            } else {
                MarkdownInlineText(
                    content: content, theme: theme,
                    font: font
                )
                .equatable()
                .accessibilityHeading(headingLevel(level))
                .markdownLinkMenu(
                    content.soleLinkTarget, onOpen: { context.onAction(.openLink($0)) })
            }
        case .rule:
            Rectangle().fill(theme.rule).frame(height: 1).accessibilityHidden(true)
        case .quote(let children):
            MarkdownBlockList(blocks: children, path: path, context: context)
                .foregroundStyle(theme.secondary)
                .padding(.horizontal, MarkdownMetrics.quoteHorizontalInset)  // .6em 1em ≈ .6em vertical, 1em horizontal
                .padding(.vertical, MarkdownMetrics.quoteVerticalInset)
                .background(
                    theme.quoteWash,
                    in: UnevenRoundedRectangle(
                        topLeadingRadius: 0, bottomLeadingRadius: 0, bottomTrailingRadius: Radius.sm,
                        topTrailingRadius: Radius.sm))
                .accessibilityIdentifier("markdown.quote")
        case .admonition(let kind, let title, let children):
            MarkdownAdmonitionView(
                kind: kind, title: title, blocks: children, path: path, context: context)
        case .list(let start, let items):
            VStack(alignment: .leading, spacing: theme.listSpacing) {
                ForEach(items.identifiedItems()) { identified in
                    HStack(alignment: .firstTextBaseline, spacing: MarkdownMetrics.listMarkerSpacing) {
                        MarkdownListMarker(
                            checked: identified.value.checked, start: start, index: identified.index,
                            theme: theme)
                        MarkdownBlockList(
                            blocks: identified.value.blocks,
                            path: path.markdownChild(identified.index),
                            context: identified.index < items.count - 1
                                ? context.settled() : context)
                    }
                }
            }.accessibilityIdentifier("markdown.list")
        case .code(let language, let content):
            MarkdownCodeBlock(
                language: language, content: content, theme: theme,
                isStreaming: context.isStreaming, codeContent: context.codeContent,
                onAction: context.onAction
            ).equatable()
        case .table(let header, let rows, let alignments):
            MarkdownTableView(
                header: header, rows: rows, alignments: alignments, path: path,
                contentVersion: context.tableVersions[path] ?? 0, theme: theme,
                typeSize: dynamicTypeSize,
                onOpenLink: { context.onAction(.openLink($0)) }
            ).equatable()
        case .unsupported(let kind, let source):
            if let unsupportedContent = context.unsupportedContent {
                unsupportedContent(kind, source)
            } else {
                Text(verbatim: source).font(theme.codeFont).textSelection(.enabled).contextMenu {
                    Button("Open content") { context.onAction(.unsupported(kind: kind, source: source)) }
                }
            }
        }
    }

    /// The heading level for VoiceOver's heading navigation, so it can step between h1 and h6 in a
    /// long answer instead of reading every heading as one undifferentiated level.
    private func headingLevel(_ level: Int) -> AccessibilityHeadingLevel {
        switch level {
        case 1: .h1
        case 2: .h2
        case 3: .h3
        case 4: .h4
        case 5: .h5
        case 6: .h6
        default: .unspecified
        }
    }
}
#endif
