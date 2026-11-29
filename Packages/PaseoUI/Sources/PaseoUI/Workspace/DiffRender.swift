#if canImport(UIKit)
import Foundation
import SwiftUI
import UIKit
import PaseoStore

// MARK: - Render values

/// The built rows for one file: the unified sections, the split pairs, or the geometry for
/// whichever layout the build was for. A layout change is part of `DiffKey`, so only one layout
/// is built at a time.
struct DiffRender: Sendable {
    let layout: DiffLayout
    /// Unified rows; empty in split layout.
    let sections: [DiffSection]
    /// Split pairs; empty in unified layout.
    let splitSections: [DiffSplitSection]
    /// The content width of the rendered layout, for the horizontal scroll view.
    let totalWidth: CGFloat
    let gutterWidth: CGFloat
    /// Per-column widths in split layout; zero in unified.
    let splitLeftWidth: CGFloat
    let splitRightWidth: CGFloat

    var isEmpty: Bool {
        switch layout {
        case .unified:
            return sections.isEmpty
        case .split:
            return splitSections.isEmpty
        }
    }
}
#endif
