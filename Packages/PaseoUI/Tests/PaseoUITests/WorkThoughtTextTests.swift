import Foundation
import Testing
@testable import PaseoUI

// The reasoning text parses a paragraph's inline Markdown once per settled paragraph. While the
// run streams, the growing last paragraph is shown literally so a token never pays a parse.

@Test func thoughtParagraphsSplitOnBlankLinesAndTrim() {
    let text = "  First thought. \n\n\n\nSecond **thought**.\n\n"
    #expect(WorkThoughtText.paragraphs(text) == ["First thought.", "Second **thought**."])
}

@Test func settledParagraphParsesInlineMarkdown() {
    let styled = WorkThoughtText.styled("Second **thought**.", streaming: false)
    #expect(String(styled.characters) == "Second thought.")
}

@Test func streamingParagraphStaysLiteral() {
    let styled = WorkThoughtText.styled("Second **thought**.", streaming: true)
    #expect(String(styled.characters) == "Second **thought**.")
}
