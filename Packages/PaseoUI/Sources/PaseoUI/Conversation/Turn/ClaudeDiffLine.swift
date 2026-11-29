#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI

/// One line of a diff, classified for colouring.
struct ClaudeDiffLine: Identifiable, Equatable, Sendable {
    enum Kind { case added, removed, context, header }
    let id: Int
    let kind: Kind
    let text: String
    /// Word-level emphasis for an edited line, set only on a removed line directly followed by an
    /// added one the parser could align. Source: `addWordHighlights` in
    /// `packages/app/src/utils/tool-call-parsers.ts`.
    var segments: [ClaudeDiffSegment]? = nil
    /// The whole line, sign included, syntax-coloured by `ClaudeDiffView` after first paint. Nil
    /// while the highlighter runs, for unknown languages and over its size cap.
    var syntax: AttributedString? = nil

    static func parse(unifiedDiff: String?, old: String?, new: String?) -> [ClaudeDiffLine] {
        let raw: [String]
        if let unifiedDiff, !unifiedDiff.isEmpty {
            raw = unifiedDiff.components(separatedBy: "\n")
        } else {
            raw =
                (old ?? "").components(separatedBy: "\n").filter { !$0.isEmpty }.map { "-" + $0 }
                + (new ?? "").components(separatedBy: "\n").filter { !$0.isEmpty }.map { "+" + $0 }
        }
        var lines = raw.enumerated().map { index, line in
            let kind: Kind =
                if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("@@") { .header }
                else if line.hasPrefix("+") { .added }
                else if line.hasPrefix("-") { .removed }
                else { .context }
            return ClaudeDiffLine(id: index, kind: kind, text: line)
        }
        addWordHighlights(to: &lines)
        return lines
    }

    // MARK: Word-level emphasis

    /// Pair each removed line with the added line directly after it. Bounds match upstream: the
    /// pair's combined content is at most 1024 UTF-16 units and the word edit distance at most 64,
    /// so a pathological pair never costs more than the preview it decorates.
    private static func addWordHighlights(to lines: inout [ClaudeDiffLine]) {
        guard lines.count > 1 else { return }
        for index in 0..<(lines.count - 1) {
            guard lines[index].kind == .removed, lines[index + 1].kind == .added,
                lines[index].text.utf16.count + lines[index + 1].text.utf16.count <= 1024,
                let pair = wordSegments(
                    before: String(lines[index].text.dropFirst()),
                    after: String(lines[index + 1].text.dropFirst()))
            else { continue }
            lines[index].segments = pair.before
            lines[index + 1].segments = pair.after
        }
    }

    /// Split into runs of word characters and runs of everything else. Matching the upstream
    /// `splitIntoWords`, consecutive non-word characters stay one run. Upstream tests `/\w/`,
    /// which is ASCII-only, so a non-ASCII identifier breaks at its first non-ASCII character.
    private static func splitIntoWords(_ text: String) -> [String] {
        var words: [String] = []
        var current = ""
        var inWord = false
        for character in text {
            let isWord =
                character.isASCII && (character.isLetter || character.isNumber || character == "_")
            if isWord {
                if !inWord, !current.isEmpty {
                    words.append(current)
                    current = ""
                }
                inWord = true
                current.append(character)
            } else {
                if inWord, !current.isEmpty {
                    words.append(current)
                    current = ""
                }
                inWord = false
                current.append(character)
            }
        }
        if !current.isEmpty { words.append(current) }
        return words
    }

    /// LCS alignment of the two word lists into changed/unchanged runs. Nil when the pair is
    /// further apart than upstream's `maxEditLength: 64`; the caller then keeps it plain.
    private static func wordSegments(
        before: String, after: String
    ) -> (before: [ClaudeDiffSegment], after: [ClaudeDiffSegment])? {
        let old = splitIntoWords(before)
        let new = splitIntoWords(after)
        let columns = new.count + 1
        // No word-count cap: the pair is already bounded to 1024 UTF-16 units, so the table is at
        // most ~513 x 513 Int16 (~0.5 MB) for a pathological alternating-character line. Upstream
        // bounds only the combined content and the edit distance, and a long word-heavy line with
        // a small edit must still get emphasis.
        var table = [Int16](repeating: 0, count: (old.count + 1) * columns)
        if !old.isEmpty, !new.isEmpty {
            for i in stride(from: old.count - 1, through: 0, by: -1) {
                for j in stride(from: new.count - 1, through: 0, by: -1) {
                    table[i * columns + j] =
                        old[i] == new[j]
                        ? table[(i + 1) * columns + j + 1] + 1
                        : max(table[(i + 1) * columns + j], table[i * columns + j + 1])
                }
            }
        }
        let common = Int(table[0])
        guard old.count + new.count - common * 2 <= 64 else { return nil }
        var beforeSegments: [ClaudeDiffSegment] = []
        var afterSegments: [ClaudeDiffSegment] = []
        var i = 0
        var j = 0
        while i < old.count, j < new.count {
            if old[i] == new[j] {
                append(old[i], changed: false, to: &beforeSegments)
                append(new[j], changed: false, to: &afterSegments)
                i += 1
                j += 1
            } else if table[(i + 1) * columns + j] >= table[i * columns + j + 1] {
                append(old[i], changed: true, to: &beforeSegments)
                i += 1
            } else {
                append(new[j], changed: true, to: &afterSegments)
                j += 1
            }
        }
        while i < old.count {
            append(old[i], changed: true, to: &beforeSegments)
            i += 1
        }
        while j < new.count {
            append(new[j], changed: true, to: &afterSegments)
            j += 1
        }
        return (beforeSegments, afterSegments)
    }

    private static func append(
        _ text: String, changed: Bool, to segments: inout [ClaudeDiffSegment]
    ) {
        if let last = segments.last, last.changed == changed {
            segments[segments.count - 1].text += text
        } else {
            segments.append(ClaudeDiffSegment(text: text, changed: changed))
        }
    }

    // MARK: Syntax documents

    /// The old and new documents this diff reconstructs, by position: context belongs to both,
    /// removed only to old, added only to new. Rebuilding whole documents (rather than tokenizing
    /// each line) gives the parser cross-line context for multi-line strings and comments, and it
    /// works when hunks carry bare `@@` headers. Source: `highlightDiffLines` in
    /// `packages/app/src/utils/diff-highlight.ts`.
    static func syntaxDocuments(_ lines: [ClaudeDiffLine]) -> (
        old: [(id: Int, code: String)], new: [(id: Int, code: String)]
    ) {
        var old: [(id: Int, code: String)] = []
        var new: [(id: Int, code: String)] = []
        old.reserveCapacity(lines.count)
        new.reserveCapacity(lines.count)
        for line in lines {
            switch line.kind {
            case .header:
                continue
            case .context:
                let code = codeText(line.text, sign: " ")
                old.append((line.id, code))
                new.append((line.id, code))
            case .removed:
                old.append((line.id, codeText(line.text, sign: "-")))
            case .added:
                new.append((line.id, codeText(line.text, sign: "+")))
            }
        }
        return (old, new)
    }

    /// The line's code without its diff prefix; an unprefixed context line keeps its text.
    private static func codeText(_ text: String, sign: String) -> String {
        text.hasPrefix(sign) ? String(text.dropFirst()) : text
    }

    /// Upstream: packages/app/src/git/diff-pane.tsx:842-847 (the "Hide whitespace" option). A
    /// removed line and the added line right after it are dropped when they match once whitespace
    /// is trimmed and collapsed. One pass over the lines, O(lines).
    static func hidingWhitespaceOnly(_ lines: [ClaudeDiffLine]) -> [ClaudeDiffLine] {
        var kept: [ClaudeDiffLine] = []
        kept.reserveCapacity(lines.count)
        var index = 0
        while index < lines.count {
            let line = lines[index]
            if line.kind == .removed, index + 1 < lines.count, lines[index + 1].kind == .added,
                normalized(line.text) == normalized(lines[index + 1].text)
            {
                index += 2
                continue
            }
            kept.append(line)
            index += 1
        }
        return kept
    }

    /// The line's content without its sign, whitespace runs collapsed to one space.
    private static func normalized(_ text: String) -> String {
        text.dropFirst().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
#endif
