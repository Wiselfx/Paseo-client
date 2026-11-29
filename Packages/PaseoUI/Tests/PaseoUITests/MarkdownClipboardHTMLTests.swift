import Testing
@testable import PaseoUI

// Mirrors upstream's `utils/rich-clipboard.test.ts`: the turn copy writes the markdown
// source as the plain flavor and its rendered form as HTML.

@Test func markdownClipboardHTMLPrefixedAndRendersStructures() {
    let source = [
        "# Heading",
        "",
        "- Parent",
        "  - Child",
        "",
        "```ts",
        "const value = 1;",
        "```",
    ].joined(separator: "\n")

    let html = MarkdownClipboardHTML.document(source)

    #expect(html.hasPrefix("<meta charset=\"utf-8\">"))
    #expect(html.contains("<h1>Heading</h1>"))
    #expect(html.contains("<ul>"))
    #expect(html.contains("Parent"))
    #expect(html.contains("Child"))
    #expect(html.contains("class=\"language-ts\""))
}

@Test func markdownClipboardHTMLEscapesRawHTML() {
    let html = MarkdownClipboardHTML.document("<script>alert(\"x\")</script>")

    #expect(!html.contains("<script>"))
    #expect(html.contains("&lt;script&gt;"))
}

@Test func markdownClipboardHTMLLinkifiesBareURLs() {
    let html = MarkdownClipboardHTML.document("https://example.com")

    #expect(html.contains("<a href=\"https://example.com\">https://example.com</a>"))
}

@Test func markdownClipboardHTMLKeepsFileLinksAndDropsUnsafeSchemes() {
    let source = [
        "[file](file:///tmp/notes.md#L4)",
        "[javascript](javascript:alert(\"x\"))",
        "[data](data:text/html,unsafe)",
        "[vbscript](vbscript:msgbox(1))",
    ].joined(separator: "\n\n")

    let html = MarkdownClipboardHTML.document(source)

    #expect(html.contains("<a href=\"file:///tmp/notes.md#L4\">file</a>"))
    #expect(!html.contains("<a href=\"javascript:"))
    #expect(!html.contains("<a href=\"data:"))
    #expect(!html.contains("<a href=\"vbscript:"))
}

@Test func markdownClipboardHTMLEscapesCodeAndLanguageInfo() {
    let html = MarkdownClipboardHTML.document(
        "```swift\nif a < b && c > \"d\" {\n```\n\n```ts\"onload=\"alert(1)\nx\n```")

    #expect(html.contains("if a &lt; b &amp;&amp; c &gt;"))
    #expect(html.contains("class=\"language-ts&quot;onload=&quot;alert(1)\""))
    #expect(!html.contains("onload=\"alert(1)\""))
}

@Test func markdownClipboardHTMLRendersTables() {
    let source = "| Name | Value |\n| --- | ---: |\n| One | Two |"

    let html = MarkdownClipboardHTML.document(source)

    #expect(html.contains("<table>"))
    #expect(html.contains("<th>Name</th>"))
    #expect(html.contains("<td align=\"right\">Two</td>"))
}
