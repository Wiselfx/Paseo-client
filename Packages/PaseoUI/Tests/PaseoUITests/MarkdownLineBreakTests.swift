import Testing

@testable import PaseoUI

/// bd20e3fe98: an HTML `<br>` is a line break in a paragraph, a list item and a table cell.
/// Inside inline code and fenced blocks it stays literal; other inline HTML stays unsupported.
struct MarkdownLineBreakTests {
    @Test(
        "br spellings become hard breaks in prose",
        arguments: ["<br>", "<BR>", "<br/>", "<br />", "<br class=\"x\">"])
    func breakTagsBecomeHardBreaks(_ tag: String) {
        let doc = MarkdownDocumentModel(source: "a\(tag)b")
        #expect(doc.blocks == [.paragraph([.text("a"), .hardBreak, .text("b")])])
    }

    @Test func breakInsideAListItemStaysInThatItem() {
        let doc = MarkdownDocumentModel(source: "- a<br>b")
        guard case .list(_, let items) = doc.blocks.first, items.count == 1 else {
            Issue.record("Expected one list item")
            return
        }
        #expect(items[0].blocks == [.paragraph([.text("a"), .hardBreak, .text("b")])])
    }

    @Test func breakInsideATableCellKeepsTheColumns() {
        let doc = MarkdownDocumentModel(
            source: "| A | B |\n| --- | --- |\n| a<br>b | c |")
        guard case .table(let header, let rows, _) = doc.blocks.first else {
            Issue.record("Expected GFM table")
            return
        }
        #expect(header.count == 2)
        #expect(rows.count == 1)
        #expect(rows[0].count == 2)
        #expect(rows[0][0] == [.text("a"), .hardBreak, .text("b")])
        #expect(rows[0][0].map(\.plainText).joined() == "a\nb")
        #expect(rows[0][1] == [.text("c")])
    }

    @Test func breakInsideCodeStaysLiteral() {
        #expect(
            MarkdownDocumentModel(source: "`a<br>b`").blocks == [
                .paragraph([.code("a<br>b")])
            ])
        #expect(
            MarkdownDocumentModel(source: "```\na<br>b\n```").blocks == [
                .code(language: nil, content: "a<br>b\n")
            ])
    }

    @Test func otherInlineHTMLStaysUnsupported() {
        let doc = MarkdownDocumentModel(source: "a<sub>b</sub>c")
        guard case .paragraph(let parts) = doc.blocks.first else {
            Issue.record("Expected paragraph")
            return
        }
        #expect(parts.contains(.unsupported(kind: .html, source: "<sub>")))
        #expect(!parts.contains(.hardBreak))
    }
}
