#if canImport(UIKit)
/// What the Changes page diffs: the working tree, or the branch against its base.
///
/// `String`-backed so the comparison can be remembered per workspace (`@AppStorage`): upstream
/// persists it per workspace and reopens the diff a review was built from.
enum ChangesCompare: String {
    case uncommitted
    case base

    /// The review-draft scope's mode string.
    var mode: String { rawValue }
}
#endif
