#if canImport(UIKit)
import Foundation

/// One hunk in the split layout: its pinned header and the paired old/new rows.
struct DiffSplitSection: Identifiable, Sendable {
    let hunk: Int
    let header: String
    let rows: [DiffSplitRow]
    /// The source diff lines this section stands for, matching the unified section's `rows.count`.
    /// Pairs are not lines: a replacement pair covers two.
    let sourceLineCount: Int

    var id: Int { hunk }

    /// The leading pairs that cover at most `limit` source lines, for a long hunk's first rows.
    func prefix(sourceLines limit: Int) -> [DiffSplitRow] {
        var shown = 0
        var result: [DiffSplitRow] = []
        result.reserveCapacity(rows.count)
        for row in rows {
            let count = row.sourceLineCount
            if shown + count > limit { break }
            shown += count
            result.append(row)
        }
        return result
    }
}
#endif
