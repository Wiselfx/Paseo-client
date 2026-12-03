import Foundation
import Testing

@testable import PaseoUI

/// The structural half `ClaudeRevealProse` and the streaming harness share: part keys survive
/// settle, only the open parts are transient, and every base offset is UTF-16 like the piece
/// identities that consume it.
@Suite struct StreamingProsePipelineTests {
    private typealias Pipeline = StreamingProsePipeline

    @Test func partKeysSurviveSettleAndTheTailCloses() {
        var pipeline = Pipeline()
        let text = "First line.\n\nSecond line.\n\nThird line.\n\nFourth line.\n"
        var liveParts: [Pipeline.Part] = []
        for prefix in Self.linePrefixes(text) {
            liveParts = pipeline.parts(prefix, live: true)
        }
        #expect(liveParts.count > 1)
        #expect(liveParts.last?.key == "tail")
        // Both the open tail and the last head part can still grow: the head part is the block
        // the next line completes, exactly as `StreamingProsePipeline` and `ClaudeRevealProse`
        // document. Every part before them is sealed.
        #expect(liveParts.dropLast(2).allSatisfy { !$0.isOpen })
        #expect(liveParts.dropLast().last?.isOpen == true)

        // Settle must not fall back to one "whole" part: the head keys stay, and only the open
        // parts stop being open.
        let settled = pipeline.parts(text, live: false)
        #expect(settled.map(\.key) == liveParts.map(\.key))
        #expect(settled.allSatisfy { !$0.isOpen })
        #expect(settled.map(\.text).joined() == text)
    }

    @Test func partBaseOffsetsAreUTF16() {
        var pipeline = Pipeline()
        // The emoji is one Character but two UTF-16 units; a Character-based offset would put
        // the tail one unit early and shift every block identity after it.
        let text = "😀 Intro.\n\nSecond block.\n\nThird block.\n\nTail."
        let parts = pipeline.parts(text, live: true)
        #expect(parts.count > 1)
        var offset = 0
        for part in parts {
            #expect(part.baseOffset == offset)
            offset += part.text.utf16.count
        }
    }

    @Test func aMessageThatNeverStreamedIsOneClosedPart() {
        var pipeline = Pipeline()
        let text = "History.\n\nNever streamed.\n"
        let parts = pipeline.parts(text, live: false)
        #expect(parts == [Pipeline.Part(key: "whole", text: text, baseOffset: 0, isOpen: false)])
    }

    private static func linePrefixes(_ text: String) -> [String] {
        var prefixes: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if character == "\n" || character == "\r\n" || character == "\r" {
                prefixes.append(current)
            }
        }
        if prefixes.last != current { prefixes.append(current) }
        return prefixes
    }
}
