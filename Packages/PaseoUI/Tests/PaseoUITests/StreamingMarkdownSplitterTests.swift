import Foundation
import Testing

@testable import PaseoUI

/// Streaming head/tail splitting, ported from upstream
/// `components/markdown/streaming.ts` and `streaming.test.ts`.
@Suite struct StreamingMarkdownSplitterTests {
    private typealias Splitter = StreamingMarkdownSplitter
    private typealias Split = StreamingMarkdownSplitter.Split

    /// Records what the splitter parsed. A reference type so the @Sendable parser closure can
    /// record without capturing a local variable.
    private final class ParserRecorder: @unchecked Sendable {
        var inputs: [String] = []
    }

    private func splitOnce(_ text: String) -> Split {
        var splitter = Splitter()
        return splitter.split(text)
    }

    /// Every prefix ending on a completed line, the way a streaming message grows.
    private func linePrefixes(_ source: String) -> [String] {
        let chars = Array(source)
        var prefixes: [String] = []
        var index = 0
        while index < chars.count {
            if chars[index] == "\n" {
                prefixes.append(String(chars[0...index]))
            }
            index += 1
        }
        return prefixes
    }

    private func longReply(sections: Int) -> String {
        (0..<sections).map { index in
            """
            ## \(index + 1). Area \(index)

            The list batches the pending text node only when the [text](https://example.com/\(index)) changed. Q&A, `a && b` and [x] stay literal.

            - Keep **first paint** under `\(index)ms`
              - Measured with `performance.mark("\(index)")`
            - Avoid layout thrash during `scroll`

            1. Snapshot the state
               1. Freeze everything before the last blank line
            2. Commit once per frame

            > **Note:** the anchor invalidates a frozen prefix.
            >
            > > Nested: the parser measures the tool output.

            #### Checklist

            - [x] Baseline captured on desktop
            - [ ] Baseline captured on Android

            | Step | Result |
            | --- | --- |
            | \(index) | Ready |

            ![Diagram \(index)](https://example.com/\(index).png)

            ---

            """
        }.joined()
    }

    // MARK: - Boundary

    @Test func commitsEarlierBlocksOnlyAfterTheFollowingLineIsComplete() {
        let pending = splitOnce("First.\n\nSecond")
        #expect(pending.head.isEmpty)
        #expect(pending.tail == "First.\n\nSecond")
        let complete = splitOnce("First.\n\nSecond\n")
        #expect(complete.head == ["First.\n\n"])
        #expect(complete.tail == "Second\n")
    }

    @Test(arguments: [
        "| A | B |\n| --- | --- |\n| x | y |\n",
        "```ts\nconst value = 1;\n```\n",
        "<div>\nbody\n\nmore\n</div>\n",
        "- [x] done\n- [ ] open\n",
    ])
    func keepsAnUnfinishedConstructTogether(block: String) {
        let prefix = "Introduction.\n\n"
        let source = prefix + block
        let split = splitOnce(source)
        #expect(split.head.joined().count <= prefix.count)
        #expect(split.head.joined() + split.tail == source)
        var previous = 0
        var splitter = Splitter()
        for text in linePrefixes(source) {
            let headCount = splitter.split(text).head.joined().count
            #expect(headCount >= previous, "prefix \(text.count) of \(source)")
            previous = headCount
        }
    }

    @Test func preservesIndentationThatControlsFencesAndListContinuation() {
        for tail in ["   ```ts\n   const n = 1;\n", "   - first\n     continued\n"] {
            let source = "Intro.\n\n\(tail)"
            let split = splitOnce(source)
            #expect(split.head == ["Intro.\n\n"])
            #expect(split.tail == tail)
        }
    }

    @Test func commitsTaskListsAndLiteralBracketsOnceALaterBlockStarts() {
        for block in ["- [x] done\n- [ ] open", "Read [the notes] first.", "Q&A: `a && b`"] {
            let source = "Intro.\n\n\(block)\n\nNext.\n\nEnd.\n"
            let split = splitOnce(source)
            #expect(split.head.joined() == "Intro.\n\n\(block)\n\nNext.\n\n")
        }
    }

    @Test func keepsHTMLAndEverythingAfterItInTheTail() {
        let split = splitOnce("Intro.\n\n<div>body</div>\n\nNext.\n\nEnd.\n")
        #expect(split.head.joined() == "Intro.\n\n")
    }

    @Test func rendersAMessageWithALinkDefinitionAsOneDocument() {
        let source = "See [label].\n\nNext.\n\n[label]: /target\n\nEnd.\n"
        let target = "See [label].\n\nNext.\n\n[label]: /target\n"
        for text in linePrefixes(source) where text.hasPrefix(target) {
            #expect(splitOnce(text).head.isEmpty, "prefix \(text.count)")
        }
        // Before the definition arrives, the reference is plain text and its block commits.
        if let definitionStart = source.range(of: "[label]:")?.lowerBound {
            let prefix = String(source[..<definitionStart])
            #expect(splitOnce(prefix).head.joined() == "See [label].\n\n")
        }
        #expect(splitOnce("[label]: /target\n\nSee [label].\n\nEnd.\n").head.isEmpty)
    }

    @Test func startsOverWhenTheSourceNoLongerExtendsWhatItSplit() {
        var splitter = Splitter()
        #expect(splitter.split("First.\n\nSecond.\n").head == ["First.\n\n"])
        #expect(splitter.split("Other.\n\nText.\n").head == ["Other.\n\n"])
        // Same UTF-8 length but different content: the count fast path must still reset.
        #expect(splitter.split("Fresh.\n\nTexu.\n").head == ["Fresh.\n\n"])
        #expect(splitter.split("[a]: /b\n\nOther.\n").head.isEmpty)
        #expect(splitter.split("Fresh.\n\nText.\n").head == ["Fresh.\n\n"])
        // An appended grapheme must cross the UTF-8-offset boundary intact. The blank line
        // keeps the emoji its own block, so the split has a committed head and an open tail.
        let emoji = "Fresh.\n\nText.\n\n😀 tail\n"
        let split = splitter.split(emoji)
        #expect(split.head == ["Fresh.\n\nText.\n\n"])
        #expect(split.tail == "😀 tail\n")
    }

    // MARK: - Long replies and incremental parsing

    @Test func keepsTheTailToTheLastBlockAcrossALongReply() {
        let reply = longReply(sections: 40)
        var splitter = Splitter()
        var longestTail = 0
        for text in linePrefixes(reply) {
            longestTail = max(longestTail, splitter.split(text).tail.count)
        }
        #expect(reply.count > 20_000)
        #expect(longestTail < 400)
    }

    @Test func reRendersABoundedAmountOfTheHeadPerFrame() {
        let reply = longReply(sections: 40)
        var splitter = Splitter()
        var previous: [String] = []
        var mostInOneFrame = 0
        for text in linePrefixes(reply) {
            let parts = splitter.split(text).head
            let rendered = zip(parts, previous)
                .filter { pair in pair.0 != pair.1 }
                .reduce(0) { $0 + $1.0.count }
            mostInOneFrame = max(mostInOneFrame, rendered)
            previous = parts
        }
        #expect(previous.count > 5)
        #expect(mostInOneFrame < 2500)
    }

    @Test func sealsHeadPartsAtThePartLength() {
        let reply = longReply(sections: 12)
        var splitter = Splitter()
        var split = Splitter.Split(head: [], tail: reply)
        for text in linePrefixes(reply) {
            split = splitter.split(text)
        }
        #expect(split.head.count >= 2)
        for part in split.head.dropLast() {
            #expect(part.count >= Splitter.headPartLength)
        }
        #expect(split.head.joined() + split.tail == reply)
    }

    @Test func parsesOnlyTheSourceAfterTheSettledHead() {
        let recorder = ParserRecorder()
        var splitter = Splitter(parser: { input in
            recorder.inputs.append(input)
            return Splitter.parseBlocks(input)
        })
        let blocks = (0..<200).map { "Paragraph \($0).\n\n" }.joined()
        _ = splitter.split(blocks)
        recorder.inputs = []
        let next = splitter.split(blocks + "Next.\n")
        #expect(next.head.joined() == blocks)
        #expect(recorder.inputs == ["Paragraph 199.\n\nNext.\n"])
        recorder.inputs = []
        _ = splitter.split(blocks + "Next.\nmore")
        #expect(recorder.inputs.isEmpty)
    }

    @Test func findsTheSameSplitIncrementallyAsFromScratchAtEveryPrefix() {
        let sources = [
            longReply(sections: 2),
            "Intro.\n\n[label]\n\nNext.\n\n[label]: /target\n\nEnd.\n",
            "Intro.\n\n- one\n\n  continued\n\nAfter.\n\n<div>\nbody\n</div>\n\nTail.\n",
        ]
        for source in sources {
            var incremental = Splitter()
            for text in linePrefixes(source) {
                let fromScratch = splitOnce(text)
                let stepped = incremental.split(text)
                #expect(stepped.head.joined() == fromScratch.head.joined(), "prefix \(text.count)")
                #expect(stepped.tail == fromScratch.tail, "prefix \(text.count)")
            }
        }
    }

    @Test func splitPartsRenderTheSameBlocksAsTheWholeDocument() {
        // A completed message renders unsplit in production; this checks that the parts the
        // splitter would hand the renderer still compose the same document (headings, lists,
        // tasks, quotes, tables, code, images, rules).
        let fixture = longReply(sections: 2) + "Finished.\n"
        var splitter = Splitter()
        var split = Splitter.Split(head: [], tail: fixture)
        for text in linePrefixes(fixture) {
            split = splitter.split(text)
        }
        #expect(split.head.joined() + split.tail == fixture)

        var combined: [MarkdownBlock] = []
        for part in split.head where !part.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            combined += MarkdownDocumentModel(source: part).blocks
        }
        if !split.tail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            combined += MarkdownDocumentModel(source: split.tail).blocks
        }
        #expect(combined == MarkdownDocumentModel(source: fixture).blocks)
    }

    @Test func neverLosesOrReordersSourceAcrossEveryPrefix() {
        let source = longReply(sections: 2)
        var splitter = Splitter()
        var previous = 0
        for text in linePrefixes(source) {
            let split = splitter.split(text)
            let head = split.head.joined()
            #expect(head.count >= previous, "prefix \(text.count)")
            #expect(head + split.tail == text)
            previous = head.count
        }
        #expect(previous > 1000)
    }
}
