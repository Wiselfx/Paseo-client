#if canImport(UIKit)
/// What the Changes page diffs. Mirrors upstream's `WorkingDiffComparison`
/// (`app/src/git/diff-pane.tsx:135, 284`):
/// - `all`: the whole branch against its base, working tree included.
/// - `uncommitted`: the working tree only.
/// - `base`: the committed changes, HEAD against its base.
///
/// `String`-backed so the comparison can be remembered per workspace (`@AppStorage`): upstream
/// persists it per workspace and reopens the diff a review was built from.
enum ChangesCompare: String {
    case all
    case uncommitted
    case base

    /// The review-draft scope's mode string.
    var mode: String { rawValue }

    /// The scope label upstream shows in its diff-mode menu (`workspace.git.diff.*`).
    var title: String {
        switch self {
        case .all: "All changes"
        case .uncommitted: "Uncommitted"
        case .base: "Committed"
        }
    }
}
#endif
