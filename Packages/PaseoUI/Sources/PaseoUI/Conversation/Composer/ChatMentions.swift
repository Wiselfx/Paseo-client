#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI
import UIKit

/// The draft-text half of the mention popover, pure so the draft observer can ask without
/// reading anything else from the conversation (P3).
enum ChatMentions {
    /// Characters that end a mention token. Upstream's `INVALID_MENTION_QUERY_CHARS`
    /// (`file-mention-autocomplete.ts`) rejects whitespace, quotes and angle brackets, so an
    /// email such as `<name@host>` or a finished quoted mention never opens the menu or
    /// steals Return.
    private static let invalidQueryCharacters = CharacterSet(charactersIn: "\"'<>")
        .union(.whitespacesAndNewlines)

    /// The `@token` query while `text` ends in one mention token. A `@` after an email
    /// local-part character is an address, not a mention (upstream skips `[\w+]` before `@`).
    static func query(in text: String) -> String? {
        guard let at = text.lastIndex(of: "@") else { return nil }
        if let previous = text[..<at].last, isEmailLocalPartCharacter(previous) { return nil }
        let query = String(text[text.index(after: at)...])
        guard query.rangeOfCharacter(from: invalidQueryCharacters) == nil else { return nil }
        return query
    }

    /// Quote a path for insertion (`"path with spaces"`), escaping any embedded quote.
    /// Upstream's `formatQuotedFileMentionPath` quotes every mention; the quotes keep a path
    /// with spaces one token in the sent prompt. The replacement drops the `@` (upstream
    /// `applyFileMentionReplacement`), so the draft holds `"README.md"`.
    static func quotedPath(_ path: String) -> String {
        "\"" + path.replacing("\"", with: "\\\"") + "\""
    }

    private static func isEmailLocalPartCharacter(_ character: Character) -> Bool {
        guard character.isASCII else { return false }
        return character.isLetter || character.isNumber || character == "_" || character == "+"
    }
}
#endif
