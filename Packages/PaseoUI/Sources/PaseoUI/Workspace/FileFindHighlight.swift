#if canImport(UIKit)
import Foundation

/// What the code view needs to draw a find result: the query's match lines and the one on
/// screen. A value, so `WorkspaceCodeView` can compare it without observing the model.
struct FileFindHighlight: Equatable, Sendable {
    var query = ""
    /// 1-based lines that contain at least one match.
    var matchLines: Set<Int> = []
    /// The 1-based line of the current match, when there is one.
    var currentLine: Int?
}
#endif
