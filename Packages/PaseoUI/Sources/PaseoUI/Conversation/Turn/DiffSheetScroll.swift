#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI

/// The whole diff in the sheet: wrap (vertical scroll only) or scroll both ways. Upstream:
/// packages/app/src/git/diff-pane.tsx:842-847 (wrap vs scroll labels).
struct DiffSheetScroll: View {
    let lines: [ClaudeDiffLine]
    let wrap: Bool

    var body: some View {
        // One scroll view, so flipping Wrap keeps the reader's offset instead of rebuilding a
        // second identity at the top. Switch the axes by value; the content follows the same flag.
        let axes: Axis.Set = wrap ? .vertical : [.vertical, .horizontal]
        ScrollView(axes) {
            DiffLazyLineStack(lines: lines, wrap: wrap)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: .infinity)
    }
}
#endif
