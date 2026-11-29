import Foundation
import Markdown
import PaseoStore

public indirect enum MarkdownBlock: Equatable, Sendable {
    case paragraph([MarkdownInline]), heading(level: Int, content: [MarkdownInline])
    case quote([MarkdownBlock]), rule
    /// A GitHub alert (CH22): the marker line is consumed, `title` is the custom title or the
    /// kind's default, and `blocks` is the rest of the quote.
    case admonition(kind: MarkdownAdmonitionKind, title: String, blocks: [MarkdownBlock])
    case list(start: Int?, items: [MarkdownListItem])
    case code(language: String?, content: String)
    case table(header: [[MarkdownInline]], rows: [[[MarkdownInline]]], alignments: [MarkdownColumnAlignment])
    case unsupported(kind: MarkdownUnsupportedKind, source: String)
}
extension MarkdownBlock {
    static func convert(_ node: any Markup) -> MarkdownBlock {
        convert(node, context: MarkdownInlineContext(home: nil))
    }

    static func convert(_ node: any Markup, context: MarkdownInlineContext) -> MarkdownBlock {
        switch node {
        case let n as Paragraph: .paragraph(n.children.flatMap { MarkdownInline.convertList($0, context: context) })
        case let n as Heading:
            .heading(
                level: n.level,
                content: n.children.flatMap { MarkdownInline.convertList($0, context: context) })
        case let n as BlockQuote:
            convertAdmonition(n, context: context)
                ?? .quote(n.children.map { convert($0, context: context) })
        case is ThematicBreak: .rule
        case let n as CodeBlock: .code(language: n.language, content: n.code)
        case let n as OrderedList:
            .list(
                start: Int(n.startIndex),
                items: n.children.compactMap {
                    ($0 as? ListItem).map { convertItem($0, context: context) }
                })
        case let n as UnorderedList:
            .list(
                start: nil,
                items: n.children.compactMap {
                    ($0 as? ListItem).map { convertItem($0, context: context) }
                })
        case let n as Table:
            .table(
                header: n.head.children.map {
                    $0.children.flatMap { MarkdownInline.convertList($0, context: context) }
                },
                rows: n.body.children.map {
                    $0.children.map {
                        $0.children.flatMap { MarkdownInline.convertList($0, context: context) }
                    }
                },
                alignments: n.columnAlignments.map { $0 == .right ? .right : $0 == .center ? .center : .left })
        case let n as HTMLBlock: .unsupported(kind: .html, source: n.rawHTML)
        default: .unsupported(kind: .other, source: node.format())
        }
    }
    private static func convertItem(_ item: ListItem, context: MarkdownInlineContext) -> MarkdownListItem {
        .init(
            checked: item.checkbox.map { $0 == .checked },
            blocks: item.children.map { convert($0, context: context) })
    }

    /// CH22: swift-markdown has no admonitions extension, so the first paragraph's leading
    /// `[!TYPE]` marker is read here and removed from the body. The marker must start the
    /// quote: a `[!NOTE]` deeper in the paragraph, or in a nested quote, stays literal text.
    private static func convertAdmonition(
        _ quote: BlockQuote, context: MarkdownInlineContext
    ) -> MarkdownBlock? {
        guard let first = quote.children.first as? Paragraph else { return nil }
        let inlines = first.children.flatMap { MarkdownInline.convertList($0, context: context) }
        guard case .text(let head)? = inlines.first,
            let marker = MarkdownAdmonitionKind.marker(in: head)
        else { return nil }
        var blocks: [MarkdownBlock] = []
        let body = strippingMarkerLine(from: inlines)
        if !body.isEmpty { blocks.append(.paragraph(body)) }
        blocks.append(
            contentsOf: quote.children.dropFirst().map { convert($0, context: context) })
        return .admonition(
            kind: marker.kind,
            title: marker.title.isEmpty ? marker.kind.defaultTitle : marker.title,
            blocks: blocks)
    }

    /// Drops the marker's text and the line break that ended its line, plus the spaces the
    /// source left before the body on the same line.
    private static func strippingMarkerLine(from inlines: [MarkdownInline]) -> [MarkdownInline] {
        var rest = Array(inlines.dropFirst())
        if case .softBreak? = rest.first { rest.removeFirst() }
        if case .hardBreak? = rest.first { rest.removeFirst() }
        if case .text(let text)? = rest.first {
            let trimmed = String(text.drop(while: { $0 == " " || $0 == "\t" }))
            if trimmed.isEmpty {
                rest.removeFirst()
                if case .softBreak? = rest.first { rest.removeFirst() }
                if case .hardBreak? = rest.first { rest.removeFirst() }
            } else {
                rest[0] = .text(trimmed)
            }
        }
        return rest
    }
}
