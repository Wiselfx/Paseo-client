#if canImport(UIKit)
import Foundation

/// The `ForEach` identity of one markdown block, list item or table row: its position.
struct MarkdownStableID: Hashable {
    let index: Int
}
#endif
