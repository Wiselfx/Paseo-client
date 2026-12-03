#if canImport(UIKit)
import XCTest

@testable import PaseoUI

/// RC27: the in-file find model counts matches, reports the current one, wraps navigation and
/// matches case-insensitively. The count is debounced and runs off the main actor, so each test
/// waits for the in-flight recount rather than reading `matches` on the same turn.
@MainActor
final class FileFindModelTests: XCTestCase {
    func testCountsOccurrencesAcrossLines() async {
        let model = FileFindModel()
        model.reload(lines: ["let a = 1", "let b = a", "a"])
        model.query = "a"
        model.applyQuery()
        await model.waitForRecount()
        XCTAssertEqual(model.matches, [1, 2, 3])
        XCTAssertEqual(model.matchLines, Set([1, 2, 3]))
        XCTAssertEqual(model.currentLine, 1)
    }

    func testCaseInsensitive() async {
        let model = FileFindModel()
        model.reload(lines: ["Alpha", "alpha"])
        model.query = "ALPHA"
        model.applyQuery()
        await model.waitForRecount()
        XCTAssertEqual(model.matches, [1, 2])
    }

    func testNavigationWraps() async {
        let model = FileFindModel()
        model.reload(lines: ["a", "a", "a"])
        model.query = "a"
        model.applyQuery()
        await model.waitForRecount()
        model.next()
        XCTAssertEqual(model.currentLine, 2)
        model.next()
        XCTAssertEqual(model.currentLine, 3)
        model.next()
        XCTAssertEqual(model.currentLine, 1)
        model.previous()
        XCTAssertEqual(model.currentLine, 3)
    }

    func testEmptyQueryHasNoMatches() async {
        let model = FileFindModel()
        model.reload(lines: ["a", "b"])
        model.query = ""
        model.applyQuery()
        await model.waitForRecount()
        XCTAssertTrue(model.matches.isEmpty)
        XCTAssertNil(model.currentLine)
    }

    func testReloadKeepsQueryAndReclampsIndex() async {
        let model = FileFindModel()
        model.reload(lines: ["hit", "hit", "hit"])
        model.query = "hit"
        model.applyQuery()
        await model.waitForRecount()
        model.next()
        model.next()
        XCTAssertEqual(model.currentLine, 3)
        model.reload(lines: ["hit"])
        await model.waitForRecount()
        XCTAssertEqual(model.matches, [1])
        XCTAssertEqual(model.currentLine, 1)
    }

    /// A 10,000-line log: the recount finishes and caps at the limit without blocking the caller.
    func testLargeDocumentCapsAtMatchLimit() async {
        let model = FileFindModel()
        model.reload(lines: Array(repeating: "needle", count: 10_500))
        model.query = "needle"
        model.applyQuery()
        await model.waitForRecount()
        XCTAssertEqual(model.matches.count, FileFindModel.matchLimit)
        XCTAssertTrue(model.limited)
        XCTAssertEqual(model.matches.first, 1)
        XCTAssertEqual(model.matches.last, FileFindModel.matchLimit)
    }
}
#endif
