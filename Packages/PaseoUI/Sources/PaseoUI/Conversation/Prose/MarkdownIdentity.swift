#if canImport(UIKit)
import Foundation

extension Array {
    /// Wraps each value with a stable `ForEach` identity.
    ///
    /// Every sibling is identified by its position. A streamed document only ever grows at
    /// its end, so an existing sibling's position never changes while it streams. Identifying
    /// settled values by a content hash instead changed the identity of the previous last
    /// block the moment the next one arrived, tearing down its subtree: an open code sheet
    /// dismissed, a paragraph's selection dropped, a code block's scroll reset. Position keeps
    /// that state mounted; a rare re-parse that inserts a block above an open one rebinds the
    /// open block's state to its successor, which is acceptable because settled text is
    /// immutable and only the last block grows.
    func identifiedValues() -> [MarkdownIdentifiedValue<Element>] {
        enumerated().map { index, value in
            MarkdownIdentifiedValue(
                id: MarkdownStableID(open: false, value: index, occurrence: 0),
                index: index, value: value)
        }
    }
}

extension Array where Element == MarkdownBlock {
    /// Blocks with their stable identities; see `identifiedValues()`.
    func identifiedBlocks() -> [MarkdownIdentifiedValue<MarkdownBlock>] {
        identifiedValues()
    }
}

extension Array where Element == MarkdownListItem {
    /// List items get the same treatment; the ordered-list number needs the index.
    func identifiedItems() -> [MarkdownIdentifiedValue<MarkdownListItem>] {
        identifiedValues()
    }
}

extension Array where Element == [[MarkdownInline]] {
    /// Table rows, identified by their position.
    func identifiedRows() -> [MarkdownIdentifiedValue<[[MarkdownInline]]>] {
        identifiedValues()
    }
}
#endif
