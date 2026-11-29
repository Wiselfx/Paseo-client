#if canImport(UIKit)
import SwiftTerm
import SwiftUI

/// The terminal find session: the query, the current match and its count, driven straight through
/// SwiftTerm's search API on the attached `TerminalView`.
///
/// Upstream keeps find state per pane (`packages/app/src/terminal/find/index.tsx`), and a retained
/// tab keeps its own widget while it stays mounted, so one model per `PaseoTerminalView` gives the
/// same ownership on iOS. The model never owns the emulator: the representable points `view` at
/// the one it made, and the weak reference clears when that view goes away.
@MainActor
@Observable
final class TerminalFindModel {
    /// Upstream stops counting and marking matches at 20,000
    /// (`terminal-emulator-runtime.ts`, `FIND_HIGHLIGHT_LIMIT`), and a count at the cap reads
    /// "20000+".
    static let matchLimit = 20_000
    /// Upstream's search is a literal, case-insensitive match with regex off
    /// (`terminal-emulator-runtime.ts`, `find`); SwiftTerm's defaults are the same options.
    static let options = SearchOptions(caseSensitive: false, regex: false, wholeWord: false)

    /// The widget is up. Closing clears its highlights but keeps the query, as upstream's `close`
    /// does, so the next open restores and re-runs it (`show`). The selected match stays selected
    /// while find is closed, matching upstream's `find.clear()`.
    private(set) var isOpen = false
    /// The query field's text.
    var query = ""
    /// 1-based position of the selected match; 0 when none is selected or it is past the cap.
    private(set) var index = 0
    /// Matches counted, capped at `matchLimit`.
    private(set) var total = 0
    /// The count reached the cap, so the status reads "+" (upstream `limited`).
    private(set) var limited = false
    /// Bumped on every open request so the bar refocuses and selects its query, including when it
    /// is already up and Command+F is pressed again.
    private(set) var focusRequest = 0
    /// Bumped when the terminal leaves the screen. The bar resigns the keyboard without closing, so
    /// a hidden tab's query field cannot keep the keyboard away from the visible terminal.
    private(set) var focusDismissRequest = 0

    /// The emulator this session searches. Weak: the view outlives the page's state in neither
    /// direction, and a dismantled emulator must not be held by a model.
    @ObservationIgnored weak var view: (any TerminalSearchSurface)?

    var canNavigate: Bool { total > 0 }

    /// Opens the widget. A first open with a stored query re-runs it, matching upstream's
    /// `show()`; an open while it is already up only asks for focus. An empty query is not
    /// searched, so opening find does not clear a text selection the user made in the terminal.
    func open() {
        let wasOpen = isOpen
        isOpen = true
        focusRequest &+= 1
        view?.highlightsAllSearchMatches = true
        if !wasOpen, !query.isEmpty {
            // A closed session keeps its last match selected (upstream keeps the selection), so
            // clear it before re-running: upstream's reopened addon has no last result and starts
            // again from the first match.
            view?.clearSelection()
            search(query)
        }
    }

    /// Runs a query from the field. An empty query clears the highlights and the selection.
    func search(_ text: String) {
        if query != text { query = text }
        guard let view else {
            resetCounts()
            return
        }
        guard !text.isEmpty else {
            // SwiftTerm's find with an empty term drops the host's highlight pattern and the
            // selection without touching the buffer.
            view.findNext("", options: Self.options, scrollToResult: true)
            resetCounts()
            return
        }
        view.findNext(text, options: Self.options, scrollToResult: true)
        recount(in: view)
    }

    /// Steps to the next or previous match. SwiftTerm's engine wraps at the ends.
    func step(forward: Bool) {
        guard let view, !query.isEmpty else { return }
        if forward {
            view.findNext(query, options: Self.options, scrollToResult: true)
        } else {
            view.findPrevious(query, options: Self.options, scrollToResult: true)
        }
        recount(in: view)
    }

    /// Closes the widget: drops the decorations but keeps the query and the selected match, and
    /// gives the terminal the keyboard back (upstream `close`: `find.clear()` then
    /// `focusTerminal()`; `clear()` disposes the addon without touching the selection).
    func close() {
        isOpen = false
        view?.clearSearchHighlights()
        resetCounts()
        if let view { _ = view.becomeFirstResponder() }
    }

    /// Drops the query field's focus without closing the widget or touching the emulator. A
    /// retained tab that leaves the screen calls this so its hidden field cannot hold the keyboard.
    func dismissFocus() {
        focusDismissRequest &+= 1
    }

    private func recount(in view: any TerminalSearchSurface) {
        let summary = view.searchMatchSummary(query, options: Self.options, limit: Self.matchLimit)
        index = summary.index
        total = summary.total
        limited = summary.total >= Self.matchLimit
    }

    private func resetCounts() {
        index = 0
        total = 0
        limited = false
    }
}
#endif
