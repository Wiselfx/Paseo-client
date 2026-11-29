import Foundation

/// Renders Markdown to the HTML flavor of the pasteboard, the way upstream's rich
/// clipboard does (`utils/rich-clipboard.ts`): the markdown is parsed with the app's
/// own renderer model, raw HTML stays literal, and only safe link schemes become
/// anchors. The fragment is prefixed with a charset meta tag so a rich paste target
/// decodes non-ASCII text correctly.
///
/// The plain flavor is the markdown source itself; this is only the `text/html` half.
enum MarkdownClipboardHTML {
    /// Upstream prefixes every rich payload with this (`createMarkdownClipboardContent`).
    static let prefix = "<meta charset=\"utf-8\">"

    static func document(_ markdown: String) -> String {
        prefix + renderBlocks(MarkdownDocumentModel(source: markdown).blocks)
    }

    // MARK: - Blocks

    private static func renderBlocks(_ blocks: [MarkdownBlock]) -> String {
        blocks.map { renderBlock($0) }.joined()
    }

    private static func renderBlock(_ block: MarkdownBlock) -> String {
        switch block {
        case .paragraph(let content):
            return "<p>\(renderInline(content))</p>\n"
        case .heading(let level, let content):
            let tag = "h\(min(max(level, 1), 6))"
            return "<\(tag)>\(renderInline(content))</\(tag)>\n"
        case .quote(let children):
            return "<blockquote>\n\(renderBlocks(children))</blockquote>\n"
        case .admonition(_, _, let children):
            // Admonitions are block containers; the pasteboard keeps their content as a quote.
            return "<blockquote>\n\(renderBlocks(children))</blockquote>\n"
        case .rule:
            return "<hr>\n"
        case .list(let start, let items):
            return renderList(start: start, items: items)
        case .code(let language, let content):
            return renderCode(language: language, content: content)
        case .table(let header, let rows, let alignments):
            return renderTable(header: header, rows: rows, alignments: alignments)
        case .unsupported(_, let source):
            // Raw HTML and extensions the renderer does not model reach the pasteboard as
            // literal text, never as markup (upstream parses with `html: false`).
            return "<p>\(escape(source))</p>\n"
        }
    }

    private static func renderList(start: Int?, items: [MarkdownListItem]) -> String {
        let tag = start == nil ? "ul" : "ol"
        var startAttribute = ""
        if let start, start != 1 {
            startAttribute = " start=\"\(start)\""
        }
        let body = items.map { renderListItem($0) }.joined()
        return "<\(tag)\(startAttribute)>\n\(body)</\(tag)>\n"
    }

    private static func renderListItem(_ item: MarkdownListItem) -> String {
        var content: String
        if item.blocks.count == 1, case .paragraph(let paragraph) = item.blocks[0] {
            // A tight list item carries no paragraph wrapper.
            content = renderInline(paragraph)
        } else {
            content = renderBlocks(item.blocks)
        }
        if let checked = item.checked {
            content = "<input type=\"checkbox\" disabled\(checked ? " checked" : "")> " + content
        }
        return "<li>\(content)</li>\n"
    }

    private static func renderCode(language: String?, content: String) -> String {
        var languageClass = ""
        if let language {
            let trimmed = language.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                languageClass = " class=\"language-\(escapeAttribute(trimmed))\""
            }
        }
        return "<pre><code\(languageClass)>\(escape(content))</code></pre>\n"
    }

    private static func renderTable(
        header: [[MarkdownInline]],
        rows: [[[MarkdownInline]]],
        alignments: [MarkdownColumnAlignment]
    ) -> String {
        var html = "<table>\n<thead>\n<tr>\n"
        for (index, cell) in header.enumerated() {
            html += "<th\(alignmentAttribute(alignments, index))>\(renderInline(cell))</th>"
        }
        html += "\n</tr>\n</thead>\n"
        if !rows.isEmpty {
            html += "<tbody>\n"
            for row in rows {
                html += "<tr>"
                for (index, cell) in row.enumerated() {
                    html += "<td\(alignmentAttribute(alignments, index))>\(renderInline(cell))</td>"
                }
                html += "</tr>\n"
            }
            html += "</tbody>\n"
        }
        html += "</table>\n"
        return html
    }

    private static func alignmentAttribute(
        _ alignments: [MarkdownColumnAlignment],
        _ index: Int
    ) -> String {
        guard index < alignments.count else { return "" }
        return switch alignments[index] {
        case .left: ""
        case .center: " align=\"center\""
        case .right: " align=\"right\""
        }
    }

    // MARK: - Inline

    private static func renderInline(_ inline: [MarkdownInline]) -> String {
        inline.map { renderInline($0) }.joined()
    }

    private static func renderInline(_ inline: MarkdownInline) -> String {
        switch inline {
        case .text(let text):
            return escape(text)
        case .softBreak:
            return "\n"
        case .hardBreak:
            return "<br>\n"
        case .code(let code):
            return "<code>\(escape(code))</code>"
        case .emphasis(let children):
            return "<em>\(renderInline(children))</em>"
        case .strong(let children):
            return "<strong>\(renderInline(children))</strong>"
        case .strikethrough(let children):
            return "<del>\(renderInline(children))</del>"
        case .link(let destination, let children):
            return renderLink(destination: destination, children: children)
        case .image(let image):
            return renderImage(image)
        case .unsupported(_, let source):
            return escape(source)
        }
    }

    private static func renderLink(destination: String, children: [MarkdownInline]) -> String {
        let label = renderInline(children)
        guard let href = safeHref(destination) else { return label }
        return "<a href=\"\(escapeAttribute(href))\">\(label)</a>"
    }

    private static func renderImage(_ image: MarkdownImage) -> String {
        guard let source = safeHref(image.source) else { return escape(image.alt) }
        var attributes = " src=\"\(escapeAttribute(source))\" alt=\"\(escapeAttribute(image.alt))\""
        if let title = image.title, !title.isEmpty {
            attributes += " title=\"\(escapeAttribute(title))\""
        }
        return "<img\(attributes)>"
    }

    // MARK: - Safety

    /// The markdown-it contract upstream relies on: relative destinations and anchors
    /// survive, `file://` workspace links are kept, and script-bearing schemes are
    /// rendered as plain text. This mirrors `assistant-markdown-parser.ts`, which allows
    /// `file://` on top of markdown-it's blocklist.
    private static func safeHref(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("javascript:") || lower.hasPrefix("vbscript:") { return nil }
        if lower.hasPrefix("file:") { return lower.hasPrefix("file://") ? trimmed : nil }
        if lower.hasPrefix("data:") {
            let imagePrefixes = ["data:image/gif", "data:image/png", "data:image/jpeg", "data:image/webp"]
            guard imagePrefixes.contains(where: { lower.hasPrefix($0) }) else { return nil }
        }
        return trimmed
    }

    private static func escape(_ text: String) -> String {
        text.replacing("&", with: "&amp;")
            .replacing("<", with: "&lt;")
            .replacing(">", with: "&gt;")
    }

    private static func escapeAttribute(_ text: String) -> String {
        escape(text).replacing("\"", with: "&quot;")
    }
}
