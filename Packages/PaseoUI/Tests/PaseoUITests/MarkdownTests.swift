import Foundation
import Testing
@testable import PaseoUI

@Test func markdownParsesHeadingsRulesAndNestedInlineSemantics() {
    let doc = MarkdownDocumentModel(source: "## A **bold and *italic*** title\n\n---\n\nText with `code` and ~~old~~.")
    #expect(
        doc.blocks == [
            .heading(
                level: 2,
                content: [.text("A "), .strong([.text("bold and "), .emphasis([.text("italic")])]), .text(" title")]),
            .rule,
            .paragraph([.text("Text with "), .code("code"), .text(" and "), .strikethrough([.text("old")]), .text(".")])
        ])
}
@Test func markdownPreservesOrderedStartNestedListAndTaskState() {
    let doc = MarkdownDocumentModel(source: "3. Third\n   - Nested\n4. Fourth\n\n- [x] Done\n- [ ] Pending")
    guard case .list(let start, let items) = doc.blocks[0] else {
        Issue.record("Expected ordered list")
        return
    }
    #expect(start == 3)
    #expect(items.count == 2)
    #expect(
        items[0].blocks == [
            .paragraph([.text("Third")]), .list(start: nil, items: [.init(blocks: [.paragraph([.text("Nested")])])])
        ])
    guard case .list(_, let tasks) = doc.blocks[1] else {
        Issue.record("Expected task list")
        return
    }
    #expect(tasks.map(\.checked) == [true, false])
}
@Test func markdownQuotesRetainMultipleParagraphsAndLists() {
    let doc = MarkdownDocumentModel(source: "> One\n>\n> Two\n>\n> - Item")
    #expect(
        doc.blocks == [
            .quote([
                .paragraph([.text("One")]), .paragraph([.text("Two")]),
                .list(start: nil, items: [.init(blocks: [.paragraph([.text("Item")])])])
            ])
        ])
}
@Test func markdownCodePreservesWhitespaceAndDoesNotParseMarkup() {
    let source = "```swift\n  let value = \"**literal**\"\n\n```"
    #expect(
        MarkdownDocumentModel(source: source).blocks == [
            .code(language: "swift", content: "  let value = \"**literal**\"\n\n")
        ])
    #expect(
        MarkdownDocumentModel(source: "```python\nprint('streaming')").blocks == [
            .code(language: "python", content: "print('streaming')\n")
        ])
}
@Test func markdownTableAlignmentsEscapesAndMissingCells() {
    let doc = MarkdownDocumentModel(
        source: "| Name | Count | Note |\n| :--- | ---: | :---: |\n| A\\|B | 2 | **bold** |\n| C | 3 |")
    guard case .table(let header, let rows, let alignments) = doc.blocks.first else {
        Issue.record("Expected GFM table")
        return
    }
    #expect(header.count == 3)
    #expect(rows.count == 2)
    #expect(alignments == [.left, .right, .center])
    #expect(rows[0][0] == [.text("A|B")])
    #expect(rows[0][2] == [.strong([.text("bold")])])
    #expect(rows[1][2].isEmpty)
}
@Test func markdownLinksImagesAndLineBreaksRemainValueData() {
    let source =
        "[Guide](https://example.com/guide) ![A **garden**](https://example.com/image.png \"Caption\")\nsoft  \nhard"
    let doc = MarkdownDocumentModel(source: source)
    guard case .paragraph(let parts) = doc.blocks[0] else {
        Issue.record("Expected paragraph")
        return
    }
    #expect(parts.contains(.link(destination: "https://example.com/guide", children: [.text("Guide")])))
    #expect(parts.contains(.image(.init(source: "https://example.com/image.png", title: "Caption", alt: "A garden"))))
    #expect(parts.contains(.softBreak))
    #expect(parts.contains(.hardBreak))
    #expect(doc.source == source)
}
@Test func markdownHTMLIsLiteralAndUnsupportedExtensionsAreExplicit() {
    #expect(
        MarkdownDocumentModel(source: "<script>alert('hello')</script>").blocks == [
            .unsupported(kind: .html, source: "<script>alert('hello')</script>\n")
        ])
    let literal = MarkdownDocumentModel(source: "$x^2$ and \\(y\\)")
    guard case .paragraph(let content) = literal.blocks[0] else {
        Issue.record("Expected literal math paragraph")
        return
    }
    #expect(content.map(\.plainText).joined().contains("$x^2$"))
    let custom = MarkdownDocumentModel(source: "$$x$$", blocks: [.unsupported(kind: .math, source: "x")])
    #expect(custom.blocks == [.unsupported(kind: .math, source: "x")])
}
@Test func markdownActionURLsRoundTripSpecialCharactersWithoutRequests() {
    let image = MarkdownAction.image(.init(source: "https://example.com/a?b=x&c=y#z", title: "Title &?", alt: "園 🌱"))
    #expect(MarkdownAction.decodePresentationURL(image.presentationURL!) == image)
    let math = MarkdownAction.unsupported(kind: .math, source: "x + y / z & a")
    #expect(MarkdownAction.decodePresentationURL(math.presentationURL!) == math)
    #expect(MarkdownAction.decodePresentationURL(URL(string: "https://example.com")!) == nil)
}
@Test func markdownAdmonitionsConsumeTheMarkerAndGenerateATitle() {
    let doc = MarkdownDocumentModel(source: "> [!NOTE]\n> Heads up\n>\n> - One")
    #expect(
        doc.blocks == [
            .admonition(
                kind: .note, title: "Note",
                blocks: [
                    .paragraph([.text("Heads up")]),
                    .list(
                        start: nil,
                        items: [.init(blocks: [.paragraph([.text("One")])])]),
                ])
        ])
}
@Test func markdownAdmonitionMarkerMustBeTheWholeLine() {
    // Upstream's md4c compares the whole line against `[!TYPE]`: trailing text leaves the quote
    // plain and shows the marker literally.
    let titled = MarkdownDocumentModel(source: "> [!warning] Be careful\n> Body")
    #expect(
        titled.blocks == [
            .quote([
                .paragraph([.text("[!warning] Be careful"), .softBreak, .text("Body")])
            ])
        ])
    let url = MarkdownDocumentModel(source: "> [!NOTE] https://example.com")
    #expect(
        url.blocks == [
            .quote([
                .paragraph([
                    .text("[!NOTE] "),
                    .link(
                        destination: "https://example.com",
                        children: [.text("https://example.com")]),
                ])
            ])
        ])
    let empty = MarkdownDocumentModel(source: "> [!tip]")
    #expect(empty.blocks == [.admonition(kind: .tip, title: "Tip", blocks: [])])
}
@Test func markdownAdmonitionMatchesAnyCase() {
    let doc = MarkdownDocumentModel(source: "> [!WARNING]\n> Body")
    #expect(
        doc.blocks == [
            .admonition(kind: .warning, title: "Warning", blocks: [.paragraph([.text("Body")])])
        ])
}
@Test func markdownAdmonitionMarkerOnlyCountsAtTheStartOfAQuote() {
    let doc = MarkdownDocumentModel(source: "> Hello [!NOTE]")
    #expect(
        doc.blocks == [.quote([.paragraph([.text("Hello [!NOTE]")])])])
}
@Test func markdownSoleLinkTargetOnlyMatchesAWholeLinkRun() {
    let bare = MarkdownDocumentModel(source: "https://a.test")
    guard case .paragraph(let bareParts) = bare.blocks[0] else {
        Issue.record("Expected paragraph")
        return
    }
    #expect(bareParts.soleLinkTarget?.destination == "https://a.test")
    #expect(bareParts.soleLinkTarget?.label == "https://a.test")

    let mixed = MarkdownDocumentModel(source: "See [A](https://a.test) for more")
    guard case .paragraph(let mixedParts) = mixed.blocks[0] else {
        Issue.record("Expected paragraph")
        return
    }
    #expect(mixedParts.soleLinkTarget == nil)

    let two = MarkdownDocumentModel(source: "[A](https://a.test) [B](https://b.test)")
    guard case .paragraph(let twoParts) = two.blocks[0] else {
        Issue.record("Expected paragraph")
        return
    }
    #expect(twoParts.soleLinkTarget == nil)

    let file = MarkdownDocumentModel(source: "[file](paseo-file://x)")
    guard case .paragraph(let fileParts) = file.blocks[0] else {
        Issue.record("Expected paragraph")
        return
    }
    #expect(fileParts.soleLinkTarget == nil)
}

@Test func markdownContainsLinkCoversFileLinksAmongText() {
    let plain = MarkdownDocumentModel(source: "Nothing to open here.")
    guard case .paragraph(let plainParts) = plain.blocks[0] else {
        Issue.record("Expected paragraph")
        return
    }
    #expect(!plainParts.containsWebLink)

    let mixedFile = MarkdownDocumentModel(
        source: FilePathLinks.linkified(
            markdown: "Updated Sources/App/File0.swift and notes/turn-0.md beside it."))
    guard case .paragraph(let mixedParts) = mixedFile.blocks[0] else {
        Issue.record("Expected paragraph")
        return
    }
    #expect(mixedParts.containsWebLink, "the file links are why this run takes the text-view path")
    #expect(mixedParts.soleLinkTarget == nil)
}
@Test func markdownEmptyAndEscapedMarkersRemainLiteral() {
    #expect(MarkdownDocumentModel(source: " \n ").blocks.isEmpty)
    #expect(
        MarkdownDocumentModel(source: "\\*not emphasis\\* and -- literal").blocks == [
            .paragraph([.text("*not emphasis* and -- literal")])
        ])
}

// MARK: - CH29: forge shorthand and agent command links

@Test func markdownLinksGitHubForgeShorthandAgainstTheRemote() {
    let references = InlineReferenceContext(
        forge: "github", remoteURL: "git@github.com:getpaseo/paseo.git")
    let doc = MarkdownDocumentModel(
        source: "Fixed in #12, see acme/tools#4.", home: nil, references: references)
    #expect(
        doc.blocks == [
            .paragraph([
                .text("Fixed in "),
                .link(
                    destination: "https://github.com/getpaseo/paseo/issues/12",
                    children: [.text("#12")]),
                .text(", see "),
                .link(
                    destination: "https://github.com/acme/tools/issues/4",
                    children: [.text("acme/tools#4")]),
                .text("."),
            ])
        ])
}

@Test func markdownLeavesForgeShorthandPlainInCodeAndAuthoredLinks() {
    let references = InlineReferenceContext(remoteURL: "git@github.com:acme/repo.git")
    let doc = MarkdownDocumentModel(
        source: "`#12` and [#13](https://example.com) and #14", home: nil,
        references: references)
    #expect(
        doc.blocks == [
            .paragraph([
                .code("#12"),
                .text(" and "),
                .link(destination: "https://example.com", children: [.text("#13")]),
                .text(" and "),
                .link(
                    destination: "https://github.com/acme/repo/issues/14",
                    children: [.text("#14")]),
            ])
        ])
}

@Test func markdownLinksForgeShorthandInsideEmphasis() {
    let references = InlineReferenceContext(remoteURL: "git@github.com:acme/repo.git")
    let doc = MarkdownDocumentModel(
        source: "**Fixes #7**", home: nil, references: references)
    #expect(
        doc.blocks == [
            .paragraph([
                .strong([
                    .text("Fixes "),
                    .link(
                        destination: "https://github.com/acme/repo/issues/7",
                        children: [.text("#7")]),
                ])
            ])
        ])
}

@Test func markdownLinksKnownCommandsFromInlineCodeAndAuthoredLinks() {
    let references = InlineReferenceContext(commandNames: ["code-review"])
    let doc = MarkdownDocumentModel(
        source: "Run `/code-review` or [review](/code-review); `/unknown` stays.", home: nil,
        references: references)
    guard case .paragraph(let content) = doc.blocks.first else {
        Issue.record("Expected one paragraph")
        return
    }
    let inlineCommand = content.first { inline in
        if case .link(let destination, let children) = inline {
            return destination == MarkdownAction.command("/code-review").presentationURL?.absoluteString
                && children == [.code("/code-review")]
        }
        return false
    }
    #expect(inlineCommand != nil)
    #expect(content.contains(.link(destination: "/code-review", children: [.text("review")])))
    #expect(content.contains(.code("/unknown")))
}

@Test func markdownCommandLinksBeatTheLocalFileRewrite() {
    let references = InlineReferenceContext(commandNames: ["code-review"])
    let doc = MarkdownDocumentModel(
        source: "[review](/code-review)", home: "/tmp/workspace", references: references)
    #expect(
        doc.blocks == [
            .paragraph([.link(destination: "/code-review", children: [.text("review")])])
        ])
    // Without the command name the same destination stays the historical local-file link.
    let plain = MarkdownDocumentModel(source: "[review](/code-review)", home: "/tmp/workspace")
    guard case .paragraph(let content) = plain.blocks.first,
        let first = content.first, case .link(let destination, _) = first
    else {
        Issue.record("Expected a link")
        return
    }
    #expect(destination.hasPrefix("paseo-file://"))
}

@Test func markdownForgeShorthandNeedsAGitHubRemote() {
    // A non-GitHub forge keeps `#12` plain, and no remote means no shorthand either.
    let gitlab = InlineReferenceContext(
        forge: "gitlab", remoteURL: "git@gitlab.com:g/p.git")
    #expect(
        MarkdownDocumentModel(source: "#12", home: nil, references: gitlab).blocks == [
            .paragraph([.text("#12")])
        ])
    #expect(
        MarkdownDocumentModel(
            source: "#12", home: nil,
            references: InlineReferenceContext(remoteURL: "/tmp/repo.git")
        ).blocks == [.paragraph([.text("#12")])])
}

@Test func prosePathPrePassYieldsADottedCrossRepoReferenceToTheParser() {
    let references = InlineReferenceContext(remoteURL: "git@github.com:getpaseo/paseo.git")
    let pieces = richPieces("See acme/util.ts#3.", home: nil, references: references)
    guard pieces.count == 1, case .markdown(let chunk) = pieces[0] else {
        Issue.record("Expected one Markdown chunk")
        return
    }
    // The pre-pass must not wrap `acme/util.ts`, which would split the reference and leave
    // `#3` resolving against the wrong repository.
    #expect(!chunk.contains("paseo-file://"))
    #expect(
        MarkdownDocumentModel(source: chunk, home: nil, references: references).blocks == [
            .paragraph([
                .text("See "),
                .link(
                    destination: "https://github.com/acme/util.ts/issues/3",
                    children: [.text("acme/util.ts#3")]),
                .text("."),
            ])
        ])
    // Without forge references the token keeps the historical file link.
    let plain = richPieces("See acme/util.ts#3.", home: nil)
    guard plain.count == 1, case .markdown(let plainChunk) = plain[0] else {
        Issue.record("Expected one plain chunk")
        return
    }
    #expect(plainChunk.contains("paseo-file://"))
}

@Test func markdownLinkifiesBareURLsInsideEmphasis() {
    let doc = MarkdownDocumentModel(source: "**see https://swift.org/blog/**")
    #expect(
        doc.blocks == [
            .paragraph([
                .strong([
                    .text("see "),
                    .link(
                        destination: "https://swift.org/blog/",
                        children: [.text("https://swift.org/blog/")]),
                ])
            ])
        ])
}

#if canImport(UIKit)
/// A growing message must keep every existing sibling's identity: the previous last block used to
/// switch from a positional id to a content hash when the next block arrived, tearing down its
/// subtree (an open code sheet, a selection, a scroll offset). Position now identifies all siblings.
@Suite struct MarkdownIdentityTests {
@Test func markdownSiblingIdentityFollowsPosition() {
    let first: [MarkdownBlock] = [.paragraph([.text("a")])]
    let grown: [MarkdownBlock] = first + [.paragraph([.text("b")])]
    let before = first.identifiedBlocks()
    let after = grown.identifiedBlocks()
    #expect(before.count == 1)
    #expect(after.count == 2)
    #expect(before[0].id == after[0].id)
    #expect(after[0].index == 0)
    #expect(after[1].index == 1)
}
}
#endif
