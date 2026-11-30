#if canImport(UIKit)
import SwiftUI

/// The Changes page's directory tree, its folder paths and its flattened rows, remembered between
/// passes. The page's body re-runs for every observable it reads (git status pushes, PR polling,
/// sheet state, folder folds); building the tree and flattening it over the whole changed-file set
/// on each of those passes was O(n log n) of pure waste.
///
/// Keyed on `WorkspaceGitExtras.snapshotGeneration`, which is bumped whenever the diff snapshot is
/// replaced, so a genuine diff update rebuilds exactly once and unrelated passes reuse the result.
/// The rows additionally key on the collapsed set: folding a folder changes the flattening but not
/// the tree.
@MainActor final class DiffFileTreeMemo {
    private var treeGeneration: Int?
    private var cachedTree: DiffFileTree?
    private(set) var folderPaths: [String] = []
    private(set) var presentFolders: Set<String> = []

    private struct RowsKey: Equatable {
        var generation: Int
        var collapsed: Set<String>
    }
    private var rowsKey: RowsKey?
    private var cachedRows: [DiffFileTree.Row] = []

    /// The tree for `generation`, built by `build` only when the snapshot changed.
    func tree(generation: Int, build: () -> DiffFileTree) -> DiffFileTree {
        if let cachedTree, treeGeneration == generation { return cachedTree }
        let built = build()
        cachedTree = built
        treeGeneration = generation
        folderPaths = built.folderPaths
        presentFolders = Set(folderPaths)
        rowsKey = nil
        return built
    }

    /// The rows flattened with `collapsed` hidden, rebuilt only when the tree or the folds change.
    func rows(
        generation: Int, collapsed: Set<String>, of tree: DiffFileTree
    ) -> [DiffFileTree.Row] {
        let key = RowsKey(generation: generation, collapsed: collapsed)
        if rowsKey == key { return cachedRows }
        let built = tree.rows(collapsed: collapsed)
        rowsKey = key
        cachedRows = built
        return built
    }
}
#endif
