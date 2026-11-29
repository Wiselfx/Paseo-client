#if canImport(UIKit)
import PaseoProtocol
import Testing
@testable import PaseoUI

/// Ports upstream `packages/app/src/git/diff-tree.test.ts`. The picker's tree owns the
/// directories-before-files ordering, chain compression, deepest-path collapse keys and folder
/// stats; none of that is visible to a screenshot, so it is pinned here.
@MainActor
struct WorkspaceDiffFilePickerTreeTests {
    private typealias Tree = WorkspaceDiffFilePicker.Tree

    @Test func emptyTreeHasOnlyTheVirtualRoot() {
        let root = Tree.build([])
        #expect(root.path == "")
        #expect(root.name == "")
        #expect(root.children.isEmpty)
    }

    @Test func rootLevelFilesSitDirectlyUnderTheRootInPlainOrder() {
        #expect(labels(rows(paths: ["package.json", "README.md"])) == ["README.md", "package.json"])
    }

    @Test func filesNestUnderTheirDirectoryKeyedByFullPath() {
        let root = Tree.build([file("src/a.ts"), file("src/nested/b.ts")])
        #expect(root.children.count == 1)
        guard let first = root.children.first, case .folder(let src) = first else {
            Issue.record("Expected a folder for src")
            return
        }
        #expect(src.path == "src")
        #expect(src.name == "src")
        let nestedPaths = src.children.compactMap { child -> String? in
            guard case .folder(let folder) = child else { return nil }
            return folder.path
        }
        #expect(nestedPaths == ["src/nested"])
    }

    @Test func ordersDirectoriesBeforeFilesAtEveryLevel() {
        #expect(
            labels(rows(paths: ["src/a.ts", "src/z/deep.ts", "src/m/mid.ts"])) == [
                "[src]", "  [m]", "    mid.ts", "  [z]", "    deep.ts", "  a.ts",
            ])
    }

    @Test func ordersFilesWithinAFolderByBaseName() {
        #expect(labels(rows(paths: ["src/z.ts", "src/a.ts"])) == ["[src]", "  a.ts", "  z.ts"])
    }

    @Test func compressesSingleChildDirectoryChainsToTheDeepestPath() {
        let rows = rows(paths: ["packages/app/src/git/diff-pane.tsx"])
        #expect(labels(rows) == ["[packages/app/src/git]", "  diff-pane.tsx"])
        guard let first = rows.first, case .folder(let folder, let depth) = first else {
            Issue.record("Expected a folder row")
            return
        }
        #expect(folder.path == "packages/app/src/git")
        #expect(folder.name == "packages/app/src/git")
        #expect(depth == 0)
    }

    @Test func compressionStopsWhereADirectoryBranches() {
        #expect(
            labels(rows(paths: ["packages/app/a.ts", "packages/server/b.ts"])) == [
                "[packages]", "  [app]", "    a.ts", "  [server]", "    b.ts",
            ])
    }

    @Test func compressionEndsAtAFileBearingDirectory() {
        #expect(
            labels(rows(paths: ["a/b/c/one.ts", "a/b/c/two.ts"])) == [
                "[a/b/c]", "  one.ts", "  two.ts",
            ])
    }

    @Test func theVirtualRootIsNeverMergedWithItsSingleChild() {
        #expect(labels(rows(paths: ["only/deep/file.ts"])) == ["[only/deep]", "  file.ts"])
    }

    @Test func collapsedFolderKeepsItsRowAndHidesDescendants() {
        let root = Tree.build([file("src/a.ts"), file("src/b.ts")])
        #expect(labels(Tree.rows(root, collapsed: ["src"])) == ["[src]"])
    }

    @Test func collapsingAParentHidesNestedFoldersAndFiles() {
        let root = Tree.build([file("src/deep/a.ts"), file("src/top.ts")])
        #expect(labels(Tree.rows(root, collapsed: ["src"])) == ["[src]"])
    }

    @Test func folderRowsSumTheirSubtreeStats() {
        let root = Tree.build([
            file("src/a.ts", additions: 3, deletions: 1),
            file("src/nested/b.ts", additions: 5, deletions: 2),
        ])
        guard
            let src = Tree.rows(root, collapsed: []).compactMap({ row -> Tree.Folder? in
                guard case .folder(let folder, _) = row, folder.path == "src" else { return nil }
                return folder
            }).first
        else {
            Issue.record("Expected the src folder row")
            return
        }
        #expect(src.additions == 8)
        #expect(src.deletions == 3)
    }

    @Test func collapsedFolderStillReportsItsFullSubtreeStats() {
        let root = Tree.build([
            file("src/a.ts", additions: 3, deletions: 1),
            file("src/b.ts", additions: 4, deletions: 0),
        ])
        let rows = Tree.rows(root, collapsed: ["src"])
        #expect(labels(rows) == ["[src]"])
        guard let first = rows.first, case .folder(let src, _) = first else {
            Issue.record("Expected the src folder row")
            return
        }
        #expect(src.additions == 7)
        #expect(src.deletions == 1)
    }

    // MARK: - Helpers

    private func file(_ path: String, additions: Int = 1, deletions: Int = 0) -> ParsedDiffFile {
        DiffMaterializer.file(
            entry: DiffEntry(
                path: path, oldPath: nil, change: .modified, content: .text,
                additions: additions, deletions: deletions, body: true),
            body: nil,
            omitted: false)
    }

    private func rows(paths: [String]) -> [Tree.Row] {
        Tree.rows(Tree.build(paths.map { file($0) }), collapsed: [])
    }

    private func labels(_ rows: [Tree.Row]) -> [String] {
        rows.map { row in
            switch row {
            case .folder(let folder, let depth):
                return String(repeating: "  ", count: depth) + "[\(folder.name)]"
            case .file(let file, let depth):
                let name = file.path.split(separator: "/").last.map(String.init) ?? file.path
                return String(repeating: "  ", count: depth) + name
            }
        }
    }
}
#endif
