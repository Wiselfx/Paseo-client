import Foundation
import Markdown
import PaseoStore

public indirect enum MarkdownInline: Equatable, Sendable {
    case text(String), softBreak, hardBreak, code(String)
    case emphasis([MarkdownInline]), strong([MarkdownInline]), strikethrough([MarkdownInline])
    case link(destination: String, children: [MarkdownInline]), image(MarkdownImage)
    case unsupported(kind: MarkdownUnsupportedKind, source: String)
    var containsInlineCode: Bool {
        switch self {
        case .code: true
        case .emphasis(let children), .strong(let children), .strikethrough(let children), .link(_, let children):
            children.contains(where: \.containsInlineCode)
        default: false
        }
    }
    public var plainText: String {
        switch self {
        case .text(let text), .code(let text), .unsupported(_, let text): text
        case .softBreak: " "
        case .hardBreak: "\n"
        case .emphasis(let children), .strong(let children), .strikethrough(let children), .link(_, let children):
            children.map(\.plainText).joined()
        case .image(let image): image.alt
        }
    }
}
extension MarkdownInline {
    static func convert(_ node: any Markup) -> MarkdownInline {
        convert(node, context: MarkdownInlineContext(home: nil))
    }

    /// The children a node contributes: one inline for most nodes, but plain text that
    /// carries bare URLs or forge references contributes more pieces, so callers flat-map.
    static func convertList(_ node: any Markup, context: MarkdownInlineContext) -> [MarkdownInline] {
        switch convert(node, context: context) {
        case .text(let text): return textPieces(text, context: context)
        case let inline: return [inline]
        }
    }

    /// Plain text becomes `.text` + `.link` pieces for bare URLs (J2 §3) and forge shorthand
    /// (CH29). Neither runs inside an authored link, and neither runs inside inline code (a
    /// different node).
    static func textPieces(_ text: String, context: MarkdownInlineContext) -> [MarkdownInline] {
        var pieces: [MarkdownInline]
        if !context.isInsideLink, let references = context.references {
            pieces = InlineReferenceLinks.textPieces(text, context: references)
        } else {
            pieces = [.text(text)]
        }
        guard context.linkingBareURLs, !context.isInsideLink else { return pieces }
        return pieces.flatMap { piece -> [MarkdownInline] in
            guard case .text(let value) = piece else { return [piece] }
            return bareURLPieces(value)
        }
    }

    /// An inline code span naming a loaded command becomes the composer-insert link; anything
    /// else stays code (CH29, upstream `collectInlineCodePaths` + `matchCommandLink`).
    static func commandOrCode(_ code: String, context: MarkdownInlineContext) -> MarkdownInline {
        if !context.isInsideLink, let references = context.references,
            let link = InlineReferenceLinks.commandLink(code, context: references)
        {
            return link
        }
        return .code(code)
    }

    /// J2 §3: swift-markdown has no GFM autolink, so `https://swift.org/blog/` in a
    /// sentence stayed plain `.text`. Each URL becomes a `.link` whose only child is its
    /// own text, the shape an authored link has. Runs once per parse (the document
    /// cache), never per render, and never on text already inside a link.
    static func bareURLPieces(_ text: String) -> [MarkdownInline] {
        let ranges = BareURLScanner.ranges(in: text)
        guard !ranges.isEmpty else { return [.text(text)] }
        var pieces: [MarkdownInline] = []
        var cursor = text.startIndex
        for range in ranges {
            if cursor < range.lowerBound {
                pieces.append(.text(String(text[cursor..<range.lowerBound])))
            }
            let url = String(text[range])
            pieces.append(.link(destination: url, children: [.text(url)]))
            cursor = range.upperBound
        }
        if cursor < text.endIndex { pieces.append(.text(String(text[cursor...]))) }
        return pieces
    }

    static func convert(_ node: any Markup, context: MarkdownInlineContext) -> MarkdownInline {
        switch node {
        case let n as Markdown.Text: .text(n.string)
        case is SoftBreak: .softBreak
        case is LineBreak: .hardBreak
        case let n as InlineCode: commandOrCode(n.code, context: context)
        // Emphasised text carries the same bare URLs and forge references as plain text.
        case let n as Emphasis: .emphasis(n.children.flatMap { convertList($0, context: context) })
        case let n as Strong: .strong(n.children.flatMap { convertList($0, context: context) })
        case let n as Strikethrough:
            .strikethrough(n.children.flatMap { convertList($0, context: context) })
        case let n as Markdown.Link:
            .link(
                destination: context.linkDestination(n.destination ?? ""),
                children: n.children.map { convert($0, context: context.whenInsideLink) })
        case let n as Markdown.Image:
            .image(
                .init(
                    source: context.imageSource(n.source ?? ""), title: n.title,
                    alt: n.children.map { convert($0, context: context.whenInsideLink) }
                        .map(\.plainText).joined()))
        case let n as InlineHTML:
            // A `<br>` is a line break, not raw HTML the renderer cannot draw (bd20e3fe98).
            // Inside a GFM table cell the break stays in that cell's inline list, so the row
            // still has exactly the header's columns; every other inline HTML stays unsupported.
            isLineBreakHTML(n.rawHTML) ? .hardBreak : .unsupported(kind: .html, source: n.rawHTML)
        default: .unsupported(kind: .other, source: node.format())
        }
    }

    /// `<br>`, `<BR>`, `<br/>`, `<br />` and a `br` tag with attributes are line breaks. Inline
    /// code and fenced blocks are different nodes and keep their literal text.
    static func isLineBreakHTML(_ raw: String) -> Bool {
        guard let lineBreakHTML else { return false }
        let ns = raw as NSString
        return lineBreakHTML.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)) != nil
    }

    private static let lineBreakHTML = try? NSRegularExpression(
        pattern: #"^<br(?:\s[^<>]*)?\s*/?>$"#, options: [.caseInsensitive])
}
