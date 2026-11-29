#if canImport(UIKit)
import Foundation
import XCTest

@testable import PaseoUI

/// RC22: line suffixes on file path links. Mirrors upstream's `parse.test.ts` cases:
/// `filename:line`, `filename:lineStart-lineEnd`, `filename:line:column`,
/// `filename(line,column)`, `filename lines a-b`, and `#L` fragments.
final class FilePathLinksTests: XCTestCase {
    private func token(_ text: String) -> String? {
        guard let match = FilePathLinks.matches(in: text).first else { return nil }
        return (text as NSString).substring(with: match.range)
    }

    func testColonLine() {
        let matches = FilePathLinks.matches(in: "See src/app.ts:12 for the bug.")
        XCTAssertEqual(matches.count, 1)
        XCTAssertEqual(matches.first?.path, "src/app.ts")
        XCTAssertEqual(matches.first?.line, FileLineTarget(start: 12))
        XCTAssertEqual(token("See src/app.ts:12 for the bug."), "src/app.ts:12")
    }

    func testColonLineRange() {
        let matches = FilePathLinks.matches(in: "src/app.ts:12-20")
        XCTAssertEqual(matches.first?.path, "src/app.ts")
        XCTAssertEqual(matches.first?.line, FileLineTarget(start: 12, end: 20))
    }

    func testColonLineColumnKeepsTheLine() {
        let matches = FilePathLinks.matches(in: "src/app.ts:12:4")
        XCTAssertEqual(matches.first?.path, "src/app.ts")
        XCTAssertEqual(matches.first?.line, FileLineTarget(start: 12))
    }

    func testParenLineColumn() {
        let matches = FilePathLinks.matches(in: "src/app.ts(12,4)")
        XCTAssertEqual(matches.first?.path, "src/app.ts")
        XCTAssertEqual(matches.first?.line, FileLineTarget(start: 12))
    }

    func testWordLinesRange() {
        let matches = FilePathLinks.matches(in: "src/app.ts lines 12-20")
        XCTAssertEqual(matches.first?.path, "src/app.ts")
        XCTAssertEqual(matches.first?.line, FileLineTarget(start: 12, end: 20))
        XCTAssertEqual(token("src/app.ts lines 12-20"), "src/app.ts lines 12-20")
    }

    func testHashLineFragment() {
        let matches = FilePathLinks.matches(in: "src/app.ts#L81C5-L83C2")
        XCTAssertEqual(matches.first?.path, "src/app.ts")
        XCTAssertEqual(matches.first?.line, FileLineTarget(start: 81, end: 83))
    }

    func testZeroLineIsNotATarget() {
        let matches = FilePathLinks.matches(in: "x.ts:0")
        XCTAssertEqual(matches.first?.path, "x.ts")
        XCTAssertNil(matches.first?.line)
    }

    func testPlainPathStillMatches() {
        let matches = FilePathLinks.matches(in: "src/app.ts")
        XCTAssertEqual(matches.first?.path, "src/app.ts")
        XCTAssertNil(matches.first?.line)
    }

    func testVersionsAndScoresAreNotPaths() {
        XCTAssertTrue(FilePathLinks.matches(in: "version 1.2.3 and v2.0").isEmpty)
        XCTAssertTrue(FilePathLinks.matches(in: "score 98.5 then 87.2").isEmpty)
    }

    func testURLRoundTrip() throws {
        let line = try XCTUnwrap(FileLineTarget(start: 12, end: 20))
        let url = try XCTUnwrap(FilePathLinks.url(forPath: "src/app.ts", line: line))
        let target = try XCTUnwrap(FilePathLinks.target(from: url))
        XCTAssertEqual(target.path, "src/app.ts")
        XCTAssertEqual(target.line, line)
    }

    func testURLWithoutLine() throws {
        let url = try XCTUnwrap(FilePathLinks.url(forPath: "src/app.ts"))
        let target = try XCTUnwrap(FilePathLinks.target(from: url))
        XCTAssertEqual(target.path, "src/app.ts")
        XCTAssertNil(target.line)
    }

    func testOtherSchemeIsNotAFileLink() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/x.ts:12"))
        XCTAssertNil(FilePathLinks.target(from: url))
    }

    func testSplitCarriesLineFromAuthoredDestination() {
        let (path, line) = FilePathLinks.split("src/app.ts:12")
        XCTAssertEqual(path, "src/app.ts")
        XCTAssertEqual(line, FileLineTarget(start: 12))
    }

    func testSplitHashFragment() {
        let (path, line) = FilePathLinks.split("src/app.ts#L12-L20")
        XCTAssertEqual(path, "src/app.ts")
        XCTAssertEqual(line, FileLineTarget(start: 12, end: 20))
    }

    func testSplitPlainPathHasNoLine() {
        let (path, line) = FilePathLinks.split("src/app.ts")
        XCTAssertEqual(path, "src/app.ts")
        XCTAssertNil(line)
    }

    /// RC22: an authored markdown destination with a line suffix opens the right path, carrying
    /// the line, instead of treating `:12` as part of the filename.
    func testAuthoredDestinationKeepsLineSuffix() throws {
        let context = MarkdownInlineContext(home: "/home/agent")
        let urlString = context.destination("src/app.ts:12")
        let url = try XCTUnwrap(URL(string: urlString))
        let target = try XCTUnwrap(FilePathLinks.target(from: url))
        XCTAssertEqual(target.path, "src/app.ts")
        XCTAssertEqual(target.line, FileLineTarget(start: 12))
    }
}
#endif
