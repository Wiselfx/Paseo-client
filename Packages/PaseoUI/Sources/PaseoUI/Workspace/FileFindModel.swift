#if canImport(UIKit)
import Foundation
import Observation

/// Find inside one file's lines (RC27).
///
/// A literal, case-insensitive search, matching upstream's CodeMirror find (`literal: true`,
/// case-insensitive by default). Matches are counted per occurrence but reported as a
/// "current of total" position, and every match line is highlighted. Counting stops at
/// `matchLimit`, the same 10 000 bound upstream uses, and the status gains a "+" past it.
@MainActor @Observable
final class FileFindModel {
    static let matchLimit = 10_000

    /// The search text, typed by the find bar. Call `applyQuery()` after a change; a new query
    /// starts again from the first match.
    var query = ""

    /// The 1-based line of every match, in document order.
    private(set) var matches: [Int] = []
    /// True when counting stopped at `matchLimit`.
    private(set) var limited = false
    /// The match the reader is on (an index into `matches`).
    var index = 0

    private var lines: [String] = []

    /// The view-facing summary; cheap to compare, cheap to draw.
    var highlight: FileFindHighlight {
        FileFindHighlight(query: query, matchLines: matchLines, currentLine: currentLine)
    }

    var currentLine: Int? {
        matches.indices.contains(index) ? matches[index] : nil
    }

    /// Match lines as a set; recomputed with `recount`, not per body.
    private(set) var matchLines: Set<Int> = []

    /// The query changed: restart at the first match and recount.
    func applyQuery() {
        index = 0
        recount()
    }

    /// The document changed (a re-read, or a new file): re-run the current query.
    func reload(lines: [String]) {
        self.lines = lines
        recount()
        if index >= matches.count { index = 0 }
    }

    /// Step forward, wrapping at the last match (upstream's `navigate`).
    func next() {
        guard !matches.isEmpty else { return }
        index = (index + 1) % matches.count
    }

    /// Step back, wrapping at the first match.
    func previous() {
        guard !matches.isEmpty else { return }
        index = (index - 1 + matches.count) % matches.count
    }

    private func recount() {
        let needle = query
        guard !needle.isEmpty else {
            matches = []
            matchLines = []
            limited = false
            return
        }
        var found: [Int] = []
        var capped = false
        for (offset, line) in lines.enumerated() {
            var searchStart = line.startIndex
            while searchStart < line.endIndex,
                let range = line.range(
                    of: needle, options: [.caseInsensitive], range: searchStart..<line.endIndex)
            {
                if found.count == Self.matchLimit {
                    capped = true
                    break
                }
                found.append(offset + 1)
                searchStart = range.upperBound
            }
            if capped { break }
        }
        matches = found
        matchLines = Set(found)
        limited = capped
    }
}
#endif
