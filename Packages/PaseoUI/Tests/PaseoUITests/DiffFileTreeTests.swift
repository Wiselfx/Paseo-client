#if canImport(UIKit)
import Foundation
import PaseoProtocol
import Testing

@testable import PaseoUI

/// Port of upstream `packages/app/src/git/diff-tree.test.ts`: the directory tree, its
/// single-child compression, the collapse behaviour, and the ordering the Changes list renders.
struct DiffFileTreeTests {
    private func makeFile(
        path: String, additions: Int = 1, deletions: Int = 0
    ) throws -> ParsedDiffFile {
        let object: [String: Any] = [
            "path": path,
            "isNew": false,
            "isDeleted": false,
            "additions": additions,
            "deletions": deletions,
            "hunks": [],
        ]
        let data = try JSONSerialization.data(withJSONObject: object)
        return try JSONDecoder().decode(ParsedDiffFile.self, from: data)
    }

    private func tree(_ paths: [String]) throws -> DiffFileTree {
        DiffFileTree(files: try paths.map { try makeFile(path: $0) })
    }

    private func labels(_ rows: [DiffFileTree.Row]) -> [String] {
        rows.map { row -> String in
            switch row {
            case .folder(let folder):
                return String(repeating: "  ", count: folder.depth) + "[\(folder.displayName)]"
            case .file(let file):
                let name = file.file.path.split(separator: "/").last.map(String.init)
                    ?? file.file.path
                return String(repeating: "  ", count: file.depth) + name
            }
        }
    }

    @Test func emptyTreeHasNoRowsOrFolders() throws {
        let tree = try tree([])
        #expect(tree.rows(collapsed: []).isEmpty)
        #expect(tree.folderPaths.isEmpty)
    }

    @Test func rootLevelFilesSitDirectlyUnderTheRoot() throws {
        let tree = try tree(["README.md", "package.json"])
        #expect(labels(tree.rows(collapsed: [])) == ["README.md", "package.json"])
    }

    @Test func directoriesSortBeforeFilesAtEachLevel() throws {
        let tree = try tree(["README.md", "src/a.ts", "src/z/deep.ts", "src/m/mid.ts"])
        #expect(
            labels(tree.rows(collapsed: [])) == [
                "[src]",
                "  [m]",
                "    mid.ts",
                "  [z]",
                "    deep.ts",
                "  a.ts",
                "README.md",
            ])
    }

    @Test func compressesASingleChildChainKeyedByTheDeepestDirectory() throws {
        let tree = try tree(["packages/app/src/git/diff-pane.tsx"])
        let rows = tree.rows(collapsed: [])
        #expect(labels(rows) == ["[packages/app/src/git]", "  diff-pane.tsx"])
        guard case .folder(let folder)? = rows.first else {
            Issue.record("expected a folder row first")
            return
        }
        #expect(folder.dirPath == "packages/app/src/git")
    }

    @Test func stopsCompressingWhereADirectoryHasTwoChildren() throws {
        let tree = try tree(["packages/app/a.ts", "packages/server/b.ts"])
        #expect(
            labels(tree.rows(collapsed: [])) == [
                "[packages]",
                "  [app]",
                "    a.ts",
                "  [server]",
                "    b.ts",
            ])
    }

    @Test func compressesAChainThatEndsInAFileBearingDirectory() throws {
        let tree = try tree(["a/b/c/one.ts", "a/b/c/two.ts"])
        #expect(labels(tree.rows(collapsed: [])) == ["[a/b/c]", "  one.ts", "  two.ts"])
    }

    @Test func neverMergesTheVirtualRoot() throws {
        let tree = try tree(["only/deep/file.ts"])
        #expect(labels(tree.rows(collapsed: [])) == ["[only/deep]", "  file.ts"])
    }

    @Test func expandingEverythingOmitsNothing() throws {
        let tree = try tree(["src/a.ts", "src/b.ts"])
        #expect(labels(tree.rows(collapsed: [])) == ["[src]", "  a.ts", "  b.ts"])
    }

    @Test func collapsingOmitsDescendantsButKeepsTheFolderRow() throws {
        let tree = try tree(["src/a.ts", "src/b.ts"])
        #expect(labels(tree.rows(collapsed: ["src"])) == ["[src]"])
    }

    @Test func collapsingAParentHidesNestedFoldersAndFiles() throws {
        let tree = try tree(["src/deep/a.ts", "src/top.ts"])
        #expect(labels(tree.rows(collapsed: ["src"])) == ["[src]"])
    }

    @Test func folderRowsSumDescendantStats() throws {
        let files = [
            try makeFile(path: "src/a.ts", additions: 3, deletions: 1),
            try makeFile(path: "src/nested/b.ts", additions: 5, deletions: 2),
        ]
        let rows = DiffFileTree(files: files).rows(collapsed: [])
        guard case .folder(let folder)? = rows.first(where: {
            if case .folder(let row) = $0 { return row.dirPath == "src" }
            return false
        }) else {
            Issue.record("expected the src folder row")
            return
        }
        #expect(folder.additions == 8)
        #expect(folder.deletions == 3)
    }

    @Test func collapsedFolderStillReportsFullAggregateStats() throws {
        let files = [
            try makeFile(path: "src/a.ts", additions: 3, deletions: 1),
            try makeFile(path: "src/b.ts", additions: 4, deletions: 0),
        ]
        let rows = DiffFileTree(files: files).rows(collapsed: ["src"])
        guard case .folder(let folder)? = rows.first else {
            Issue.record("expected a folder row")
            return
        }
        #expect(folder.additions == 7)
        #expect(folder.deletions == 1)
    }

    @Test func fileRowsFollowTreeOrderNotPathOrder() throws {
        let tree = try tree(["src/a.ts", "src/nested/b.ts"])
        let files = tree.rows(collapsed: []).compactMap { row -> String? in
            guard case .file(let file) = row else { return nil }
            return file.file.path
        }
        #expect(files == ["src/nested/b.ts", "src/a.ts"])
    }

    @Test func collectsEveryLogicalDirectoryPath() throws {
        let tree = try tree(["packages/app/a.ts", "packages/server/b.ts"])
        #expect(tree.folderPaths.sorted() == ["packages", "packages/app", "packages/server"])
    }

    @Test func indentationStopsBudgetingForDepthPastTheCap() throws {
        let capped =
            DiffFileTree.rowLeadingPadding
            + CGFloat(DiffFileTree.maxIndentDepth) * DiffFileTree.indentPerLevel
        #expect(DiffFileTree.leadingInset(depth: DiffFileTree.maxIndentDepth) == capped)
        #expect(DiffFileTree.leadingInset(depth: DiffFileTree.maxIndentDepth + 14) == capped)
        #expect(DiffFileTree.leadingInset(depth: 0) == DiffFileTree.rowLeadingPadding)
        #expect(
            DiffFileTree.dividerInset(depth: 40)
                == capped + DiffFileTree.leadingGlyphWidth + Space.md)
    }
}
#endif
