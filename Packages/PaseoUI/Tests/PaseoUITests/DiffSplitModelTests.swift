#if canImport(UIKit)
import Foundation
import Testing
import PaseoStore
@testable import PaseoUI

/// The split-layout walk (`DiffModel.splitSections`), mirroring upstream
/// `packages/app/src/utils/diff-layout.test.ts`.
struct DiffSplitModelTests {
    @Test func pairsReplacementRunsByIndex() throws {
        let file = try makeFile([
            ("header", "@@ -10,2 +10,2 @@"),
            ("remove", "before one"),
            ("remove", "before two"),
            ("add", "after one"),
            ("add", "after two"),
        ])
        let section = try splitSection(file)
        #expect(section.rows.count == 2)
        #expect(section.sourceLineCount == 4)

        let first = try #require(section.rows.first)
        #expect(first.left?.kind == .remove)
        #expect(first.left?.text == "before one")
        #expect(first.left?.number == "10")
        #expect(first.right?.kind == .add)
        #expect(first.right?.text == "after one")
        #expect(first.right?.number == "10")

        let second = try #require(section.rows.last)
        #expect(second.left?.text == "before two")
        #expect(second.left?.number == "11")
        #expect(second.right?.text == "after two")
        #expect(second.right?.number == "11")
    }

    @Test func unmatchedAdditionsStayOnTheRight() throws {
        let file = try makeFile([
            ("header", "@@ -10,1 +10,2 @@"),
            ("remove", "before"),
            ("add", "after one"),
            ("add", "after two"),
        ])
        let section = try splitSection(file)
        #expect(section.rows.count == 2)
        #expect(section.sourceLineCount == 3)

        let first = try #require(section.rows.first)
        #expect(first.left?.text == "before")
        #expect(first.right?.text == "after one")

        let last = try #require(section.rows.last)
        #expect(last.left == nil)
        #expect(last.right?.kind == .add)
        #expect(last.right?.text == "after two")
        #expect(last.right?.number == "11")
    }

    @Test func duplicatesContextOnBothSidesWithOldAndNewAnchors() throws {
        let file = try makeFile(
            [
                ("header", "@@ -10,1 +20,1 @@"),
                ("context", "same line"),
            ], newStart: 20)
        let section = try splitSection(file)
        #expect(section.rows.count == 1)
        #expect(section.sourceLineCount == 1)

        let row = try #require(section.rows.first)
        #expect(row.left?.kind == .context)
        #expect(row.left?.text == "same line")
        #expect(row.left?.number == "10")
        #expect(row.left?.anchor?.side == .old)
        #expect(row.left?.anchor?.line == 10)
        #expect(row.right?.kind == .context)
        #expect(row.right?.text == "same line")
        #expect(row.right?.number == "20")
        #expect(row.right?.anchor?.side == .new)
        #expect(row.right?.anchor?.line == 20)
    }

    @Test func embeddedHeadersAndEmptyCellsCarryNoAnchors() throws {
        let file = try makeFile([
            ("header", "@@ -10,1 +10,2 @@"),
            ("header", "@@ nested @@"),
            ("add", "after"),
        ])
        let section = try splitSection(file)
        #expect(section.header == "@@ -10,1 +10,2 @@")

        let header = try #require(section.rows.first)
        #expect(header.header == "@@ nested @@")
        #expect(header.left == nil)
        #expect(header.right == nil)
        #expect(header.sourceLineCount == 1)

        let pair = try #require(section.rows.last)
        #expect(pair.left == nil)
        #expect(pair.right?.kind == .add)
        #expect(pair.right?.text == "after")
        #expect(pair.right?.anchor != nil)
    }

    @Test func longHunkPrefixCountsSourceLinesNotPairs() throws {
        var lines: [(String, String)] = [("header", "@@ -1,60 +1,60 @@")]
        for index in 0..<60 {
            lines.append(("remove", "old \(index)"))
            lines.append(("add", "new \(index)"))
        }
        let section = try splitSection(try makeFile(lines, oldStart: 1, newStart: 1))
        #expect(section.rows.count == 60)
        #expect(section.sourceLineCount == 120)

        let prefix = section.prefix(sourceLines: 40)
        #expect(prefix.count == 20)
        #expect(prefix.reduce(0) { $0 + $1.sourceLineCount } == 40)
    }

    @Test func gutterIsSizedFromTheMeasuredCaptionAdvance() throws {
        // Two-digit line numbers: the gutter is digits * caption advance plus the x-small gap,
        // not a fixed 8 pt per digit, so it follows the text at accessibility sizes.
        let file = try makeFile([
            ("header", "@@ -10,1 +10,1 @@"),
            ("context", "same line"),
        ])
        let render = DiffModel.render(
            file: file, hideWhitespace: false, unitWidth: 10, captionAdvance: 6, layout: .split)
        #expect(render.gutterWidth == 2 * 6 + Space.xs)
        // Two chars of slack over the widest line survive in the column width.
        #expect(render.splitLeftWidth >= render.gutterWidth)
    }

    // MARK: Helpers
    /// A one-hunk file decoded through the production response type, so the test never depends
    /// on memberwise inits that live outside the module.
    private func makeFile(
        _ lines: [(String, String)], oldStart: Int = 10, newStart: Int = 10
    ) throws -> ParsedDiffFile {
        let hunk: [String: Any] = [
            "oldStart": oldStart,
            "oldCount": 1,
            "newStart": newStart,
            "newCount": 1,
            "lines": lines.map { ["type": $0.0, "content": $0.1] },
        ]
        let payload: [String: Any] = [
            "path": "example.ts",
            "isNew": false,
            "isDeleted": false,
            "additions": 0,
            "deletions": 0,
            "hunks": [hunk],
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        return try JSONDecoder().decode(ParsedDiffFile.self, from: data)
    }

    private func splitSection(_ file: ParsedDiffFile) throws -> DiffSplitSection {
        let render = DiffModel.render(
            file: file, hideWhitespace: false, unitWidth: 8, layout: .split)
        return try #require(render.splitSections.first)
    }
}
#endif
