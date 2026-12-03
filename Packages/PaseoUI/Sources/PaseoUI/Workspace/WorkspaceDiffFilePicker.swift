#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI

/// "Jump to file": the changed-files tree presented over a workspace diff. Upstream floats this
/// overview over the compact combined diff (`packages/app/src/git/jump-to-file/index.tsx` over
/// `git/changed-files-tree.tsx`); tapping a file closes the sheet and scrolls the diff there.
/// Our diff shows one file per screen, so the diff view swaps the file it shows instead.
///
/// The sheet is a transient overview: it always opens fully expanded and never persists folder
/// state. The tree matches upstream `git/diff-tree.ts`: directories keyed by their full path,
/// directories before files in plain (locale-independent) name order, runs of single-child
/// directories compressed into one row, and folder rows carrying their subtree's stats.
struct WorkspaceDiffFilePicker: View {
    let files: [ParsedDiffFile]
    /// The file currently shown, marked in the tree.
    let selectedPath: String?
    let onSelect: (ParsedDiffFile) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Folder collapse state while the sheet is up. Reopening the sheet builds a fresh tree, so it
    /// starts fully expanded again, as upstream's transient overview does.
    @State private var collapsed: Set<String> = []
    /// The compressed tree for `files`. The sheet is transient, so it is built when the sheet's
    /// content is created rather than cached across presentations.
    private let tree: Tree.Folder

    init(
        files: [ParsedDiffFile],
        selectedPath: String?,
        onSelect: @escaping (ParsedDiffFile) -> Void
    ) {
        self.files = files
        self.selectedPath = selectedPath
        self.onSelect = onSelect
        self.tree = Tree.build(files)
    }

    var body: some View {
        let rows = Tree.rows(tree, collapsed: collapsed)
        SheetScaffold("Jump to file", detents: .mediumLarge) {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        // One shape per element: the last divider is hidden, not left out.
                        VStack(spacing: 0) {
                            RowView(
                                row: row, collapsed: collapsed, selectedPath: selectedPath,
                                onToggle: { folder in toggle(folder) },
                                onSelect: { file in choose(file) })
                            ClaudeDivider()
                                .padding(.leading, 46)
                                .opacity(index == rows.count - 1 ? 0 : 1)
                        }
                    }
                }
                .padding(.bottom, Space.md)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        // Upstream's transient overview always opens fully expanded, whatever was folded last time.
        .onAppear { collapsed = [] }
    }

    /// The left inset of a row at `depth`, capped so a deep path keeps room for its name.
    static func leadingInset(depth: Int) -> CGFloat {
        Space.lg + CGFloat(min(depth, DiffFileTree.maxIndentDepth)) * Space.lg
    }

    private func toggle(_ folder: Tree.Folder) {
        // Disclosures are silent: the visible change is the feedback.
        withAnimation(Motion.disclosure.resolved(reduceMotion: reduceMotion)) {
            if collapsed.contains(folder.path) {
                collapsed.remove(folder.path)
            } else {
                collapsed.insert(folder.path)
            }
        }
    }

    private func choose(_ file: ParsedDiffFile) {
        dismiss()
        onSelect(file)
    }
}

extension WorkspaceDiffFilePicker {
    /// The changed-files tree: directories keyed by their full path (the stable collapse identity),
    /// directories first at every level, single-child chains compressed, folder stats aggregated.
    /// Mirrors upstream `packages/app/src/git/diff-tree.ts`.
    enum Tree {
        struct Folder {
            /// The deepest full directory path this row represents; `""` for the virtual root.
            let path: String
            /// The display label; a compressed chain joins segments, e.g. "packages/app/src".
            let name: String
            let additions: Int
            let deletions: Int
            let children: [Node]
        }

        enum Node {
            case folder(Folder)
            case file(ParsedDiffFile)
        }

        enum Row: Identifiable {
            case folder(Folder, depth: Int)
            case file(ParsedDiffFile, depth: Int)

            var id: String {
                switch self {
                case .folder(let folder, _): "folder:\(folder.path)"
                case .file(let file, _): "file:\(file.id)"
                }
            }
        }

        /// A mutable build node; the converted `Folder` values are immutable.
        private final class Builder {
            let path: String
            let name: String
            var directories: [String: Builder] = [:]
            var files: [ParsedDiffFile] = []

            init(path: String, name: String) {
                self.path = path
                self.name = name
            }
        }

        static func build(_ files: [ParsedDiffFile]) -> Folder {
            let root = Builder(path: "", name: "")
            var byPath: [String: Builder] = ["": root]

            func ensure(_ dirPath: String) -> Builder {
                if let existing = byPath[dirPath] { return existing }
                let parts = dirPath.split(separator: "/")
                let name = parts.last.map(String.init) ?? ""
                let parentPath = parts.dropLast().joined(separator: "/")
                let parent = ensure(parentPath)
                let directory = Builder(path: dirPath, name: name)
                parent.directories[name] = directory
                byPath[dirPath] = directory
                return directory
            }

            for file in files {
                let parts = file.path.split(separator: "/")
                let dirPath = parts.dropLast().joined(separator: "/")
                ensure(dirPath).files.append(file)
            }
            // The virtual root is never compressed; only its subtrees are.
            return assemble(path: "", name: "", directory: root)
        }

        /// Flattens the (compressed) tree into depth-tagged rows for the list. Descendants of a
        /// collapsed directory are omitted; the folder row keeps its full aggregate stats.
        static func rows(_ root: Folder, collapsed: Set<String>) -> [Row] {
            var rows: [Row] = []
            func walk(_ folder: Folder, depth: Int) {
                for child in folder.children {
                    switch child {
                    case .folder(let childFolder):
                        rows.append(.folder(childFolder, depth: depth))
                        if !collapsed.contains(childFolder.path) {
                            walk(childFolder, depth: depth + 1)
                        }
                    case .file(let file):
                        rows.append(.file(file, depth: depth))
                    }
                }
            }
            walk(root, depth: 0)
            return rows
        }

        /// Collapses runs of single-child directories into one row, like VS Code and GitHub. The
        /// merged row shows the joined segments but keeps the deepest folder's full path as its
        /// identity.
        private static func compressed(_ directory: Builder) -> Folder {
            var node = directory
            var path = directory.path
            var name = directory.name
            while node.files.isEmpty, node.directories.count == 1,
                let only = node.directories.values.first
            {
                path = only.path
                name = name.isEmpty ? only.name : "\(name)/\(only.name)"
                node = only
            }
            return assemble(path: path, name: name, directory: node)
        }

        /// Builds one folder from its sorted children and sums their stats in the same pass.
        private static func assemble(path: String, name: String, directory: Builder) -> Folder {
            var children: [Node] = []

            let folders = directory.directories.values
                .sorted { $0.name < $1.name }
                .map { Node.folder(compressed($0)) }
            children.append(contentsOf: folders)

            let files = directory.files
                .sorted { baseName(of: $0) < baseName(of: $1) }
                .map { Node.file($0) }
            children.append(contentsOf: files)

            let additions = children.reduce(0) { $0 + stats(of: $1).additions }
            let deletions = children.reduce(0) { $0 + stats(of: $1).deletions }
            return Folder(
                path: path, name: name, additions: additions, deletions: deletions,
                children: children)
        }

        private static func stats(of node: Node) -> (additions: Int, deletions: Int) {
            switch node {
            case .folder(let folder):
                return (additions: folder.additions, deletions: folder.deletions)
            case .file(let file):
                return (additions: file.additions, deletions: file.deletions)
            }
        }

        /// The basename, which is what the tree orders and displays (the folder names the parent).
        private static func baseName(of file: ParsedDiffFile) -> String {
            file.path.split(separator: "/").last.map(String.init) ?? file.path
        }
    }
}

extension WorkspaceDiffFilePicker {
    /// One tree row. Keeping a single view type per element keeps the lazy stack's rows
    /// identity-stable; the branch lives inside.
    private struct RowView: View {
        let row: Tree.Row
        let collapsed: Set<String>
        let selectedPath: String?
        let onToggle: (Tree.Folder) -> Void
        let onSelect: (ParsedDiffFile) -> Void

        var body: some View {
            switch row {
            case .folder(let folder, let depth):
                FolderRow(
                    folder: folder, depth: depth, isCollapsed: collapsed.contains(folder.path)
                ) {
                    onToggle(folder)
                }
            case .file(let file, let depth):
                FileRow(
                    file: file, depth: depth, isSelected: file.path == selectedPath
                ) {
                    onSelect(file)
                }
            }
        }
    }

    private struct FolderRow: View {
        let folder: Tree.Folder
        let depth: Int
        let isCollapsed: Bool
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                HStack(spacing: Space.sm) {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.glyph(.small, weight: .semibold))
                        .foregroundStyle(Palette.tertiaryInk)
                        .frame(width: 22, height: 22)
                        .accessibilityHidden(true)
                    Text(folder.name)
                        .font(.paseo(.callout))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    DiffStat(added: folder.additions, removed: folder.deletions)
                }
                .padding(.leading, WorkspaceDiffFilePicker.leadingInset(depth: depth))
                .padding(.trailing, Space.lg)
                .padding(.vertical, 11)
                .contentShape(.rect)
            }
            .buttonStyle(.paseoRow)
            .accessibilityLabel(
                "\(folder.name), plus \(folder.additions), minus \(folder.deletions)")
            .accessibilityValue(isCollapsed ? "Collapsed" : "Expanded")
            .accessibilityHint(isCollapsed ? "Expands the folder" : "Collapses the folder")
        }
    }

    private struct FileRow: View {
        let file: ParsedDiffFile
        let depth: Int
        let isSelected: Bool
        let action: () -> Void

        var body: some View {
            let style = status
            Button(action: action) {
                HStack(spacing: Space.sm) {
                    Text(style.letter)
                        .font(.paseo(.codeCaption, weight: .semibold))
                        .foregroundStyle(style.tint)
                        .frame(width: 22, height: 22)
                        .background(style.tint.opacity(0.16), in: .rect(cornerRadius: Radius.sm))
                    Text(URL(filePath: file.path).lastPathComponent)
                        .font(.paseo(.codeSmall))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    DiffStat(added: file.additions, removed: file.deletions)
                }
                .padding(.leading, WorkspaceDiffFilePicker.leadingInset(depth: depth))
                .padding(.trailing, Space.lg)
                .padding(.vertical, 8)
                // The 22pt badge leaves the row 38pt at the default size; keep the 44pt tap area
                // as a minimum so the row still grows at the largest Dynamic Type sizes.
                .frame(minHeight: 44)
                .contentShape(.rect)
                .background(isSelected ? Palette.chip : Color.clear)
            }
            .buttonStyle(.paseoRow)
            .accessibilityLabel(
                "\(style.word) \(file.path), plus \(file.additions), minus \(file.deletions)")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }

        /// The same status letter as a Changes row (`ChangesFileRow`).
        private var status: (letter: String, tint: Color, word: String) {
            if file.oldPath != nil { return ("R", Palette.unread, "Renamed") }
            if file.isNew { return ("A", Palette.diffAddedInk, "Added") }
            if file.isDeleted { return ("D", Palette.diffRemovedInk, "Deleted") }
            return ("M", Palette.warning, "Modified")
        }
    }
}
#endif
