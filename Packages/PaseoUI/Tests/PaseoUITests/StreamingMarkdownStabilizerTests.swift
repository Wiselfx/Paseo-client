import Foundation
import Testing

@testable import PaseoUI

/// Streaming stabilization, ported from upstream
/// `components/markdown/streaming-stabilize.ts` and `streaming.test.ts`.
@Suite struct StreamingMarkdownStabilizerTests {
    private typealias Stabilizer = StreamingMarkdownStabilizer

    private static let pending = "(\(Stabilizer.pendingLinkDestination))"

    private func expect(_ input: String, _ expected: String) {
        #expect(Stabilizer.stabilizeStreamingMarkdown(input) == expected, "\(input)")
    }

    // MARK: - Inline code spans

    @Test func closesOrWithholdsInlineCodeSpans() {
        expect("Use `", "Use ")
        expect("Use ``", "Use ")
        expect("Use `inlineblock", "Use `inlineblock`")
        expect("Use `inlineblock`", "Use `inlineblock`")
        expect("Use ``foo ` bar", "Use ``foo ` bar``")
        expect("Use ``foo ` bar`", "Use ``foo ` bar``")
        expect("Use ``foo ` bar``", "Use ``foo ` bar``")
        expect("Use \\`literal", "Use \\`literal")
        expect("Use `a` and `b", "Use `a` and `b`")
    }

    // MARK: - Emphasis, strong, strikethrough

    @Test func withholdsBareOpenersAndClosesOpenEmphasis() {
        for input in ["This is *", "This is **", "This is ***", "This is ~~", "This is _",
                      "This is __"]
        {
            expect(input, "This is ")
        }
        expect("This is **bold", "This is **bold**")
        expect("This is **very ", "This is **very** ")
        expect("This is **bold*", "This is **bold**")
        expect("This is **bold**", "This is **bold**")
        expect("This is ***bold italic*", "This is ***bold italic***")
        expect("This is ***bold italic**", "This is ***bold italic***")
        expect("This is ~~strike~", "This is ~~strike~~")
        expect("This is __under_", "This is __under__")
    }

    @Test func closesNestedInlineConstructsInLIFOOrder() {
        expect("**bold and *italic", "**bold and *italic***")
        expect("**bold and *italic* more", "**bold and *italic* more**")
        expect("**using `code", "**using `code`**")
        expect("**using `", "**using** ")
        expect("**see [the `config", "**see [the `config`]\(Self.pending)**")
    }

    @Test func doesNotMisreadIntrawordUnderscoresMultiplicationOrSingleTildes() {
        expect("Use my_var_name", "Use my_var_name")
        expect("Use my_", "Use my_")
        expect("Result is 2 * 3", "Result is 2 * 3")
        expect("Result is 2*3", "Result is 2*3")
        expect("Takes ~50ms in ~/dev", "Takes ~50ms in ~/dev")
        expect("Escaped \\*text", "Escaped \\*text")
    }

    // MARK: - Links and images

    @Test func stabilizesLinksWithoutLeakingTheirDestination() {
        expect("See [", "See ")
        expect("See [Paseo docs", "See [Paseo docs]\(Self.pending)")
        expect("See [Paseo docs]", "See [Paseo docs]\(Self.pending)")
        expect("See [Paseo docs](", "See [Paseo docs]\(Self.pending)")
        expect(
            "See [Paseo docs](https://example.com/very/long/url",
            "See [Paseo docs]\(Self.pending)")
        expect("See [Paseo docs][ref", "See [Paseo docs]\(Self.pending)")
        expect(
            "See [Paseo docs](https://example.com/doc)",
            "See [Paseo docs](https://example.com/doc)")
    }

    @Test func handlesNestedCodeBalancedParensIdentifiersAndCJK() {
        expect("See [`src/foo.ts", "See [`src/foo.ts`]\(Self.pending)")
        expect(
            "See [Wiki](https://en.wikipedia.org/wiki/Function_(math",
            "See [Wiki]\(Self.pending)")
        expect(
            "See [Wiki](https://en.wikipedia.org/wiki/Function_(math))",
            "See [Wiki](https://en.wikipedia.org/wiki/Function_(math))")
        expect("Check arr[0", "Check arr[0")
        expect("Check arr[0]", "Check arr[0]")
        expect("查看[文档", "查看[文档]\(Self.pending)")
        expect("See [TODO] next", "See [TODO] next")
    }

    @Test func withholdsIncompleteImagesAndReferenceDefinitions() {
        expect("Done!", "Done!")
        expect("See ![", "See ")
        expect("See ![Shot](https://example.com/a.png", "See ")
        expect(
            "See ![Shot](https://example.com/a.png)",
            "See ![Shot](https://example.com/a.png)")
        expect("Intro.\n\n[ref]: https://example.com", "Intro.\n\n")
    }

    // MARK: - Headings, lists, quotes, admonitions

    @Test func withholdsUnfinishedATXHeadings() {
        expect("#", "")
        expect("##", "")
        expect("## ", "")
        expect("## **", "")
        expect("## Title", "## Title")
        expect("## **Title", "## **Title**")
        expect("#hashtag", "#hashtag")
    }

    @Test func preventsABulletDashAfterAParagraphFromFlashingAsSetext() {
        for input in ["Steps:\n-", "Steps:\n- ", "Steps:\n--", "Steps:\n="] {
            expect(input, "Steps:\n")
        }
        expect("Steps:\n- First", "Steps:\n- First")
    }

    @Test func withholdsEmptyListTaskAndThematicBreakPrefixes() {
        for input in [
            "-", "- ", "- [", "- [ ", "- [x", "- [ ]", "- [ ] ", "1", "1.", "1. ", "1. **",
            "--", "***", "___",
        ] {
            expect(input, "")
        }
        expect("- Item", "- Item")
        expect("- [ ] Task", "- [ ] Task")
        expect("- [Link", "- [Link]\(Self.pending)")
        expect("1. **First", "1. **First**")
        expect("100 items", "100 items")
    }

    @Test func withholdsEmptyQuotesAndIncompleteAdmonitions() {
        for input in [">", "> ", "> [", "> [!", "> [!NOTE", "> [!NOTE]", "> [!NOTE]\n",
                      "> [!NOTE]\n> "]
        {
            expect(input, "")
        }
        expect("> [Click", "> [Click]\(Self.pending)")
        expect("> [!NOTE]\n> Body", "> [!NOTE]\n> Body")
        expect("> Line 1\n>", "> Line 1\n>")
    }

    // MARK: - Fences, tables, HTML

    @Test func withholdsOpeningFencesAndPartialClosersInQuotesAndLists() {
        for input in [
            "Intro\n\n`", "Intro\n\n``", "Intro\n\n```", "Intro\n\n```mermaid",
            "Intro\n\n```mermaid\n",
        ] {
            expect(input, "Intro\n\n")
        }
        expect("Intro\n\n```mermaid\ngraph LR", "Intro\n\n```mermaid\ngraph LR")
        expect(
            "```ts\nconst s = `template **not bold",
            "```ts\nconst s = `template **not bold")
        expect("```ts\nconst a = 1;\n``", "```ts\nconst a = 1;\n")
        expect("```ts\nconst a = 1;\n`` ", "```ts\nconst a = 1;\n`` ")
        expect("> ```ts\n> const a = 1;\n> ``", "> ```ts\n> const a = 1;\n")
        expect("10. ```ts\n    const a = 1;\n    ``", "10. ```ts\n    const a = 1;\n")
    }

    @Test func withholdsUnconfirmedTablesAndIncompleteRows() {
        expect("Intro\n\n| A | B |", "Intro\n\n")
        expect("Intro\n\n| A | B |\n| --- |", "Intro\n\n")
        expect("Intro\n\n| A | B |\n| --- | --- |", "Intro\n\n| A | B |\n| --- | --- |")
        expect(
            "Intro\n\n| A | B |\n| --- | --- |\n| 1 | t",
            "Intro\n\n| A | B |\n| --- | --- |\n")
        expect(
            "Intro\n\n| A | B |\n| --- | --- |\n| 1 | 2 |",
            "Intro\n\n| A | B |\n| --- | --- |\n| 1 | 2 |")
        expect("| bitwise\nnot a table", "| bitwise\nnot a table")
    }

    @Test func withholdsIncompleteHTMLTagsAndComments() {
        expect("Before<br", "Before")
        expect("Before<!-- hidden", "Before")
        expect("a < b && c > d", "a < b && c > d")
        expect("List<string", "List<string")
    }

    // MARK: - Completion and pending links

    @Test func leavesCompleteTextExactlyAsHistory() {
        // Completed text is not run through the stabilizer at all; when it is, it is idempotent.
        let complete = """
            ## Summary

            Check **important details** and [docs](https://example.com/doc) plus `code`.

            - First item
            - [ ] Task item

            > [!NOTE]
            > Body text.

            ```mermaid
            graph LR
            A --> B
            ```

            | Stage | Result |
            | --- | --- |
            | One | Done |

            Finished.
            """
        #expect(Stabilizer.stabilizeStreamingMarkdown(complete) == complete)
    }

    @Test func pendingLinkIsInertWhileRealLinksForward() throws {
        let pendingURL = try #require(URL(string: Stabilizer.pendingLinkDestination))
        let realURL = try #require(URL(string: "https://example.com/doc"))
        #expect(!ClaudeMarkdownView.forwards(.openLink(pendingURL)))
        #expect(ClaudeMarkdownView.forwards(.openLink(realURL)))
        #expect(ClaudeMarkdownView.forwards(.copyCode("x")))
        // The stabilized document parses, with the label still a link.
        let document = MarkdownDocumentModel(
            source: Stabilizer.stabilizeStreamingMarkdown("See [Paseo docs"))
        guard case .paragraph(let inline)? = document.blocks.first,
            let link = inline.first(where: {
                if case .link = $0 { true } else { false }
            }),
            case .link(let destination, let label) = link
        else {
            Issue.record("expected a link in the stabilized paragraph")
            return
        }
        #expect(destination == Stabilizer.pendingLinkDestination)
        #expect(label == [.text("Paseo docs")])
    }

    // MARK: - Every character prefix

    @Test func staysIncrementalIdempotentAndParsesForEveryPrefix() {
        let sample = """
            ## Summary of `MarkdownRenderer`

            Check **important details** and [Paseo docs](https://example.com/very/long/documentation) plus `packages/app/src/components/markdown/renderer.tsx`.

            Here are the next steps:
            - First item with ~~old~~ and *new*
            - [ ] Task item

            1. **Ordered** item

            > [!NOTE]
            > Helpful callout body.

            ```mermaid
            graph LR
            A --> B
            ```

            | Stage | Result |
            | --- | --- |
            | Step 1 | Ready |
            | Step 2 | Done |

            Finished.
            """
        let chars = Array(sample)
        var incremental = StreamingMarkdownStabilizer()
        let mermaidClose =
            sample.range(of: "A --> B\n```").map {
                sample.distance(from: sample.startIndex, to: $0.upperBound)
            }
        var sawClosedFence = false

        for end in 0...chars.count {
            let prefix = String(chars[0..<end])
            let cold = Stabilizer.stabilizeStreamingMarkdown(prefix)
            let stepped = incremental.stabilize(prefix)
            #expect(stepped == cold, "incremental parity at \(end)")
            #expect(Stabilizer.stabilizeStreamingMarkdown(cold) == cold, "idempotent at \(end)")

            if let mermaidClose, end >= mermaidClose {
                sawClosedFence = true
                #expect(cold.contains("graph LR"), "closed fence kept at \(end)")
            }

            if !cold.isEmpty {
                // Must parse without crashing on every frame.
                _ = MarkdownDocumentModel(source: cold)
            }
        }
        #expect(sawClosedFence)
    }

    @Test func resetsCleanlyForADifferentMessage() {
        var incremental = StreamingMarkdownStabilizer()
        #expect(
            incremental.stabilize("```ts\nconst x = 1;\n`") == "```ts\nconst x = 1;\n")
        #expect(incremental.stabilize("Plain\nCheck `inline") == "Plain\nCheck `inline`")
    }
}
