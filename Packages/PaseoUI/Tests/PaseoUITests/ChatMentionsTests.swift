#if canImport(UIKit)
import Testing

@testable import PaseoUI

/// The mention query and quoting rules (CP22), mirroring upstream's
/// `file-mention-autocomplete.test.ts`. The menu only opens when the draft ends in a token, so
/// `query(in:)` reads the last `@` and rejects any invalid character after it.
@Suite
struct ChatMentionsTests {
    // MARK: query

    @Test func readsAMentionAtTheStart() {
        #expect(ChatMentions.query(in: "@src/components") == "src/components")
    }

    @Test func aBareAtIsAnEmptyQuery() {
        // Bare `@` opens the popover on recents/shallow rows; nil would keep it closed.
        #expect(ChatMentions.query(in: "@") == "")
    }

    @Test func rejectsAnEmailAddress() {
        #expect(ChatMentions.query(in: "alice@example.com") == nil)
    }

    @Test func rejectsAnEmailWhoseLocalPartEndsInPlus() {
        #expect(ChatMentions.query(in: "noreply+@example.com") == nil)
    }

    @Test func rejectsAPlusTaggedEmailLocalPart() {
        #expect(ChatMentions.query(in: "noreply+tag@example.com") == nil)
    }

    @Test func rejectsTheAngleBracketEmailExample() {
        #expect(ChatMentions.query(in: "user <12345+user@noreply.example.com>") == nil)
    }

    @Test func rejectsAQueryContainingAngleBrackets() {
        #expect(ChatMentions.query(in: "@foo<bar>") == nil)
    }

    @Test func rejectsAQueryEndingInAClosingAngleBracket() {
        #expect(ChatMentions.query(in: "@foo>") == nil)
    }

    @Test func rejectsAFinishedQuotedMention() {
        // After a pick the draft holds `"README.md"`; that must not reopen the menu.
        #expect(ChatMentions.query(in: "\"README.md\"") == nil)
    }

    @Test func rejectsATokenFollowedByWhitespace() {
        #expect(ChatMentions.query(in: "@ ") == nil)
    }

    @Test func stillFindsAMentionAfterAnEmail() {
        let text = "user <12345+user@noreply.example.com> and also @file"
        #expect(ChatMentions.query(in: text) == "file")
    }

    // MARK: quotedPath

    @Test func quotesAPlainPath() {
        #expect(ChatMentions.quotedPath("README.md") == "\"README.md\"")
    }

    @Test func escapesEmbeddedQuotes() {
        let quoted = ChatMentions.quotedPath("src/changed \"file\".ts")
        #expect(quoted == "\"src/changed \\\"file\\\".ts\"")
    }
}
#endif
