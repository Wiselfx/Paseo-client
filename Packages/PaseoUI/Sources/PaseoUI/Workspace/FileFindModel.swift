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
    nonisolated static let matchLimit = 10_000
    /// Typing pauses this long before a large document is recounted, so a keystroke never pays
    /// for a full scan it is about to replace.
    static let debounce: Duration = .milliseconds(120)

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
    /// The in-flight recount, so a newer query cancels the scan it replaces.
    private var recountTask: Task<Void, Never>?

    /// The view-facing summary; cheap to compare, cheap to draw.
    var highlight: FileFindHighlight {
        FileFindHighlight(query: query, matchLines: matchLines, currentLine: currentLine)
    }

    var currentLine: Int? {
        matches.indices.contains(index) ? matches[index] : nil
    }

    /// Match lines as a set; written with the recount result, not per body.
    private(set) var matchLines: Set<Int> = []

    /// The query changed: restart at the first match and recount after the typing pause.
    func applyQuery() {
        index = 0
        scheduleRecount(debounced: true)
    }

    /// The document changed (a re-read, or a new file): re-run the current query at once.
    func reload(lines: [String]) {
        self.lines = lines
        scheduleRecount(debounced: false)
    }

    /// Waits for the in-flight recount to land. The tests read the result through this; the bar's
    /// debounce means `matches` is a moment behind the typed query.
    func waitForRecount() async {
        await recountTask?.value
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

    /// Counts the query's occurrences off the main actor over a snapshot. The 10,000-line scan
    /// never stalls a keystroke's frame; the result lands only if the query is still the same.
    private func scheduleRecount(debounced: Bool) {
        recountTask?.cancel()
        let needle = query
        guard !needle.isEmpty else {
            matches = []
            matchLines = []
            limited = false
            recountTask = nil
            return
        }
        let snapshot = lines
        recountTask = Task { [weak self] in
            if debounced {
                try? await Task.sleep(for: Self.debounce)
                guard !Task.isCancelled else { return }
            }
            let result = await Self.count(needle, in: snapshot)
            guard !Task.isCancelled, let self, self.query == needle else { return }
            self.matches = result.lines
            self.matchLines = Set(result.lines)
            self.limited = result.limited
            if self.index >= self.matches.count { self.index = 0 }
        }
    }

    /// `@concurrent`: the line scan runs on the global executor, never the caller's actor.
    @concurrent
    private nonisolated static func count(
        _ needle: String, in lines: [String]
    ) async -> (lines: [Int], limited: Bool) {
        var found: [Int] = []
        var capped = false
        for (offset, line) in lines.enumerated() {
            var searchStart = line.startIndex
            while searchStart < line.endIndex,
                let range = line.range(
                    of: needle, options: [.caseInsensitive], range: searchStart..<line.endIndex)
            {
                if found.count == matchLimit {
                    capped = true
                    break
                }
                found.append(offset + 1)
                searchStart = range.upperBound
            }
            if capped { break }
        }
        return (found, capped)
    }
}
#endif
