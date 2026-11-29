#if canImport(UIKit)
import SwiftTerm

/// The slice of SwiftTerm's `TerminalView` that the find session drives. Keeping it a protocol
/// lets `TerminalFindModel` be tested without an emulator; `TerminalView` conforms through its
/// public search API (`TerminalViewSearch.swift`).
@MainActor
protocol TerminalSearchSurface: AnyObject {
    var highlightsAllSearchMatches: Bool { get set }
    @discardableResult
    func findNext(_ term: String, options: SearchOptions, scrollToResult: Bool) -> Bool
    @discardableResult
    func findPrevious(_ term: String, options: SearchOptions, scrollToResult: Bool) -> Bool
    func searchMatchSummary(
        _ term: String, options: SearchOptions, limit: Int
    ) -> (index: Int, total: Int)
    func clearSearchHighlights()
    func clearSelection()
    @discardableResult
    func becomeFirstResponder() -> Bool
}

extension TerminalView: TerminalSearchSurface {}
#endif
