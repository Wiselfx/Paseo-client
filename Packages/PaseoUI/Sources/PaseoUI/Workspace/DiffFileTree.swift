#if canImport(UIKit)
import CoreGraphics
import Foundation
import PaseoProtocol

/// The directory tree for the changed-files list, built from `ParsedDiffFile` paths.
///
/// Port of upstream `packages/app/src/git/diff-tree.ts`:
/// - directories sort before files at each level, and both sort by plain byte order (never a
///   locale-aware comparison);
/// - runs of single-child directories compress into one row (`packages/app/src`), whose
///   collapse identity is the DEEPEST directory's full, uncompressed path;
/// - folder rows carry the aggregate additions/deletions of their whole subtree;
/// - collapse state is a set of full directory paths, so folders default to expanded.
///
/// The tree is the single ordering authority for the Changes list: rows are flattened in tree
/// order rather than trusting the order the daemon sent.
struct DiffFileTree {
    /// One indentation step for a nested row.
    static let indentPerLevel: CGFloat = 16
    /// The outer edge padding of a Changes row.
    static let rowLeadingPadding: CGFloat = 14
    /// The width reserved for a row's leading glyph (status letter or folder chevron).
    static let leadingGlyphWidth: CGFloat = 22
    /// The deepest indentation drawn: six steps. Deeper paths stay readable (the full path is in
    /// the context menu) instead of squeezing their name to zero width.
    static let maxIndentDepth = 6

    /// Leading padding for a row at `depth`, so a child lines up one step under its folder.
    static func leadingInset(depth: Int) -> CGFloat {
        rowLeadingPadding + CGFloat(min(depth, maxIndentDepth)) * indentPerLevel
    }

    /// Leading padding for the divider under a row: the glyph plus its label gap.
    static func dividerInset(depth: Int) -> CGFloat {
        leadingInset(depth: depth) + leadingGlyphWidth + Space.md
    }

    struct FolderRow: Identifiable {
        /// The deepest directory this row represents, e.g. "packages/app/src".
        let dirPath: String
        /// The compressed display label, e.g. "packages/app/src".
        let displayName: String
        let depth: Int
        let additions: Int
        let deletions: Int

        var id: String { "folder:\(dirPath)" }
    }

    struct FileRow: Identifiable {
        let file: ParsedDiffFile
        let depth: Int

        var id: String { "file:\(file.id)" }
    }

    enum Row: Identifiable {
        case folder(FolderRow)
        case file(FileRow)

        var id: String {
            switch self {
            case .folder(let row): row.id
            case .file(let row): row.id
            }
        }

        var depth: Int {
            switch self {
            case .folder(let row): row.depth
            case .file(let row): row.depth
            }
        }
    }

    private struct Directory {
        let dirPath: String
        let displayName: String
        let childDirectories: [Directory]
        let files: [ParsedDiffFile]
        let additions: Int
        let deletions: Int
    }

    private let topLevelDirectories: [Directory]
    private let rootFiles: [ParsedDiffFile]

    init(files: [ParsedDiffFile]) {
        let root = RawDirectory(dirPath: "", name: "")
        var directories: [String: RawDirectory] = ["": root]

        func ensureDirectory(_ path: String) -> RawDirectory {
            if let existing = directories[path] { return existing }
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            let name = parts.last.map(String.init) ?? path
            let parentPath = parts.dropLast().joined(separator: "/")
            let parent = ensureDirectory(parentPath)
            let directory = RawDirectory(dirPath: path, name: name)
            parent.childDirPaths.append(path)
            directories[path] = directory
            return directory
        }

        for file in files {
            let parts = file.path.split(separator: "/", omittingEmptySubsequences: false)
            let parentPath = parts.dropLast().joined(separator: "/")
            ensureDirectory(parentPath).files.append(file)
        }

        for directory in directories.values {
            directory.childDirPaths.sort { lhs, rhs in
                (directories[lhs]?.name ?? "") < (directories[rhs]?.name ?? "")
            }
            directory.files.sort { DiffFileTree.fileName($0.path) < DiffFileTree.fileName($1.path) }
        }

        func compress(_ node: RawDirectory) -> Directory {
            var name = node.name
            var dirPath = node.dirPath
            var files = node.files
            var children = node.childDirPaths.compactMap { directories[$0] }.map { compress($0) }
            // Merge a chain of single-child directories, like VS Code and GitHub. A directory
            // holding any file is never merged, because that file is another child.
            while files.isEmpty && children.count == 1 {
                let only = children[0]
                name += "/" + only.displayName
                dirPath = only.dirPath
                files = only.files
                children = only.childDirectories
            }
            var additions = files.reduce(0) { $0 + $1.additions }
            var deletions = files.reduce(0) { $0 + $1.deletions }
            for child in children {
                additions += child.additions
                deletions += child.deletions
            }
            return Directory(
                dirPath: dirPath, displayName: name, childDirectories: children, files: files,
                additions: additions, deletions: deletions)
        }

        topLevelDirectories = root.childDirPaths.compactMap { directories[$0] }.map { compress($0) }
        rootFiles = root.files
    }

    /// Every directory path in the compressed tree, for "collapse all folders".
    var folderPaths: [String] {
        var paths: [String] = []
        func walk(_ directory: Directory) {
            paths.append(directory.dirPath)
            for child in directory.childDirectories {
                walk(child)
            }
        }
        for directory in topLevelDirectories {
            walk(directory)
        }
        return paths
    }

    /// Flatten the tree into depth-tagged rows, omitting the descendants of collapsed folders.
    /// Directory rows still report their full subtree stats while collapsed.
    func rows(collapsed: Set<String>) -> [Row] {
        var result: [Row] = []
        func walk(_ directory: Directory, depth: Int) {
            result.append(
                .folder(
                    FolderRow(
                        dirPath: directory.dirPath, displayName: directory.displayName,
                        depth: depth, additions: directory.additions,
                        deletions: directory.deletions)))
            guard !collapsed.contains(directory.dirPath) else { return }
            for child in directory.childDirectories {
                walk(child, depth: depth + 1)
            }
            for file in directory.files {
                result.append(.file(FileRow(file: file, depth: depth + 1)))
            }
        }
        for directory in topLevelDirectories {
            walk(directory, depth: 0)
        }
        // Root-level files come after every directory, matching the per-level ordering.
        for file in rootFiles {
            result.append(.file(FileRow(file: file, depth: 0)))
        }
        return result
    }

    private static func fileName(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    private final class RawDirectory {
        let dirPath: String
        let name: String
        var childDirPaths: [String] = []
        var files: [ParsedDiffFile] = []

        init(dirPath: String, name: String) {
            self.dirPath = dirPath
            self.name = name
        }
    }
}
#endif
