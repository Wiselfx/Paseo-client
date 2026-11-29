#if canImport(UIKit)
import Foundation

/// A split diff row: the old and new cells, or an embedded hunk header spanning both columns.
///
/// Rows pair replacement runs by index (first removed line against first added line) exactly as
/// upstream's `buildSplitDiffRows` does; context rows appear on both sides.
struct DiffSplitRow: Identifiable, Equatable, Sendable {
    let id: Int
    /// A hunk header that is not the section's pinned header, drawn across both columns.
    var header: String? = nil
    let left: DiffSplitCell?
    let right: DiffSplitCell?

    /// The source diff lines this pair stands for: a context pair is one line, a replacement pair
    /// two, and a one-sided pair one. The lengths drive the long-hunk collapse and its label, so
    /// split counts lines rather than pairs just like the unified layout.
    var sourceLineCount: Int {
        if header != nil { return 1 }
        if left?.kind == .context { return 1 }
        return (left == nil ? 0 : 1) + (right == nil ? 0 : 1)
    }
}
#endif
