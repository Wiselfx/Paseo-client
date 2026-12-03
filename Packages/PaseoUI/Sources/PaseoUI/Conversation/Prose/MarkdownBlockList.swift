#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// A stack of markdown blocks: the document itself, a quote's children or one list item's
/// blocks. Quotes and lists render their children through another `MarkdownBlockList`; being
/// named views, the two can contain each other without type erasure, so SwiftUI keeps the
/// concrete subtree to diff.
struct MarkdownBlockList: View {
    let blocks: [MarkdownBlock]
    /// The path of the block (or list item) these blocks are the children of; empty for the
    /// document. A child's own path is this one plus its position (`String.markdownChild`).
    let path: String
    let context: MarkdownRenderContext

    var body: some View {
        VStack(alignment: .leading, spacing: context.theme.blockSpacing) {
            ForEach(blocks.identifiedBlocks()) { identified in
                // A block with a later sibling is closed: an open fence runs to the end of its
                // container, so it is never followed by another block. It settles now instead of
                // waiting for the turn to end, which also lets a closed html/svg fence offer
                // Preview mid-stream.
                MarkdownBlockView(
                    block: identified.value, path: path.markdownChild(identified.index),
                    context: identified.index < blocks.count - 1 ? context.settled() : context)
                    .equatable()
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
