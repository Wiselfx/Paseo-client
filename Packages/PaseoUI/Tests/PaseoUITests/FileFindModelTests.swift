#if canImport(UIKit)
import XCTest

@testable import PaseoUI

/// RC27: the in-file find model counts matches, reports the current one, wraps navigation and
/// matches case-insensitively.
@MainActor
final class FileFindModelTests: XCTestCase {
    func testCountsOccurrencesAcrossLines() {
        let model = FileFindModel()
        model.reload(lines: ["let a = 1", "let b = a", "a"])
        model.query = "a"
        model.applyQuery()
        XCTAssertEqual(model.matches, [1, 2, 3])
        XCTAssertEqual(model.matchLines, Set([1, 2, 3]))
        XCTAssertEqual(model.currentLine, 1)
    }

    func testCaseInsensitive() {
        let model = FileFindModel()
        model.reload(lines: ["Alpha", "alpha"])
        model.query = "ALPHA"
        model.applyQuery()
        XCTAssertEqual(model.matches, [1, 2])
    }

    func testNavigationWraps() {
        let model = FileFindModel()
        model.reload(lines: ["a", "a", "a"])
        model.query = "a"
        model.applyQuery()
        model.next()
        XCTAssertEqual(model.currentLine, 2)
        model.next()
        XCTAssertEqual(model.currentLine, 3)
        model.next()
        XCTAssertEqual(model.currentLine, 1)
        model.previous()
        XCTAssertEqual(model.currentLine, 3)
    }

    func testEmptyQueryHasNoMatches() {
        let model = FileFindModel()
        model.reload(lines: ["a", "b"])
        model.query = ""
        model.applyQuery()
        XCTAssertTrue(model.matches.isEmpty)
        XCTAssertNil(model.currentLine)
    }

    func testReloadKeepsQueryAndReclampsIndex() {
        let model = FileFindModel()
        model.reload(lines: ["hit", "hit", "hit"])
        model.query = "hit"
        model.applyQuery()
        model.next()
        model.next()
        XCTAssertEqual(model.currentLine, 3)
        model.reload(lines: ["hit"])
        XCTAssertEqual(model.matches, [1])
        XCTAssertEqual(model.currentLine, 1)
    }
}
#endif
