#if canImport(UIKit)
import Foundation

/// A 1-based line or line range named by a file link (`app.ts:12`, `app.ts:12-20`,
/// `app.ts#L12-L20`) or by a find result. `end` is absent for a single-line target.
///
/// The initializer rejects a zero/negative start and an end before the start, so every value
/// that exists is safe to hand to a scroll target.
struct FileLineTarget: Equatable, Sendable {
    let start: Int
    let end: Int?

    init?(start: Int, end: Int? = nil) {
        guard start > 0 else { return nil }
        if let end, end < start { return nil }
        self.start = start
        self.end = end
    }
}
#endif
