#if canImport(UIKit)
import SwiftTerm
import Testing

@testable import PaseoUI

/// GT51: the terminal find session's state transitions and counts, independent of the emulator.
/// The bar's strings and the SwiftTerm wiring are covered by the type tests and the device run.
@Suite @MainActor
struct TerminalFindTests {
    @MainActor
    private final class FakeSearch: TerminalSearchSurface {
        var highlightsAllSearchMatches = false
        var summary = (index: 0, total: 0)
        private(set) var nextTerms: [String] = []
        private(set) var previousTerms: [String] = []
        private(set) var highlightClears = 0
        private(set) var selectionClears = 0
        private(set) var focusRequests = 0

        func findNext(_ term: String, options: SearchOptions, scrollToResult: Bool) -> Bool {
            nextTerms.append(term)
            return summary.total > 0
        }

        func findPrevious(_ term: String, options: SearchOptions, scrollToResult: Bool) -> Bool {
            previousTerms.append(term)
            return summary.total > 0
        }

        func searchMatchSummary(
            _ term: String, options: SearchOptions, limit: Int
        ) -> (index: Int, total: Int) {
            summary
        }

        func clearSearchHighlights() {
            highlightClears += 1
        }

        func clearSelection() {
            selectionClears += 1
        }

        func becomeFirstResponder() -> Bool {
            focusRequests += 1
            return true
        }
    }

    @Test func openingMarksMatchesAndRunsTheStoredQuery() {
        let surface = FakeSearch()
        let model = TerminalFindModel()
        model.view = surface
        model.query = "needle"
        surface.summary = (1, 3)

        model.open()

        #expect(model.isOpen)
        #expect(surface.highlightsAllSearchMatches)
        #expect(surface.nextTerms == ["needle"])
        #expect(model.index == 1)
        #expect(model.total == 3)
        #expect(model.canNavigate)
    }

    @Test func typingSearchesAndAnEmptyQueryClearsTheSelection() {
        let surface = FakeSearch()
        let model = TerminalFindModel()
        model.view = surface

        surface.summary = (2, 5)
        model.search("a.b")
        #expect(surface.nextTerms == ["a.b"])
        #expect(model.index == 2)
        #expect(model.total == 5)

        model.search("")
        #expect(surface.nextTerms.last == "")
        #expect(model.index == 0)
        #expect(model.total == 0)
        #expect(!model.canNavigate)
    }

    @Test func steppingUsesTheCurrentQueryForwardAndBack() {
        let surface = FakeSearch()
        let model = TerminalFindModel()
        model.view = surface
        surface.summary = (1, 2)
        model.search("x")

        surface.summary = (2, 2)
        model.step(forward: true)
        #expect(surface.nextTerms == ["x", "x"])
        #expect(model.index == 2)

        surface.summary = (1, 2)
        model.step(forward: false)
        #expect(surface.previousTerms == ["x"])
        #expect(model.index == 1)
    }

    @Test func closingClearsHighlightsKeepsTheQuerySelectionAndFocusesTheTerminal() {
        let surface = FakeSearch()
        let model = TerminalFindModel()
        model.view = surface
        surface.summary = (1, 1)
        model.search("needle")
        model.open()

        model.close()

        #expect(!model.isOpen)
        #expect(surface.highlightClears == 1)
        #expect(surface.selectionClears == 0, "upstream's find.clear() keeps the selection")
        #expect(surface.focusRequests == 1)
        #expect(model.total == 0)
        #expect(model.query == "needle", "upstream's close keeps the query for the next open")
    }

    @Test func reopeningRerunsTheRetainedQuery() {
        let surface = FakeSearch()
        let model = TerminalFindModel()
        model.view = surface
        surface.summary = (1, 1)
        model.query = "needle"

        model.open()
        model.close()
        model.open()

        #expect(model.isOpen)
        #expect(surface.nextTerms == ["needle", "needle"])
        #expect(surface.selectionClears == 2, "each open re-runs from the first match")
        #expect(model.focusRequest == 2)
    }

    @Test func aCountAtTheCapIsLimited() {
        let surface = FakeSearch()
        let model = TerminalFindModel()
        model.view = surface
        surface.summary = (0, TerminalFindModel.matchLimit)

        model.search("x")

        #expect(model.total == TerminalFindModel.matchLimit)
        #expect(model.limited)
    }

    @Test func hidingDismissesFocusWithoutClosing() {
        let model = TerminalFindModel()
        model.query = "needle"
        model.open()

        model.dismissFocus()

        #expect(model.focusDismissRequest == 1)
        #expect(model.isOpen)
    }
}
#endif
