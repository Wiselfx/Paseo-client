#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI

/// One changed file at its tree depth: status letter, file name (and old path), +/- stat. Opens
/// the file's diff; the context menu copies paths and offers discard.
struct ChangesFileRow: View {
    let file: ParsedDiffFile
    /// The checkout's working directory, for "Copy path".
    let cwd: String
    let canDiscard: Bool
    /// Tree indentation; 0 for a root-level file.
    var depth: Int = 0
    let onOpen: () -> Void
    let onDiscard: () -> Void

    @Environment(\.toast) private var toast
    @Environment(\.mentionInChat) private var mentionInChat

    var body: some View {
        if file.isDeleted {
            row
        } else {
            row.draggable(file.path)
        }
    }

    /// The row itself. A deleted file is neither draggable nor offered "Add to chat": upstream
    /// passes `fileExists={!file.isDeleted}` to the actions menu, which hides the action, and
    /// disables its drag source the same way (`git/file-header.tsx`).
    private var row: some View {
        let style = statusStyle
        return Button(action: onOpen) {
            HStack(spacing: Space.md) {
                Text(style.letter)
                    .font(.paseo(.codeCaption, weight: .semibold))
                    .foregroundStyle(style.tint)
                    .frame(width: 22, height: 22)
                    .background(style.tint.opacity(0.16), in: .rect(cornerRadius: Radius.sm))
                VStack(alignment: .leading, spacing: 2) {
                    // The tree's folder rows carry the directory; the file row shows its name.
                    Text(fileName)
                        .font(.paseo(.codeSmall))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let oldPath = file.oldPath {
                        Text("from \(oldPath)")
                            .font(.paseo(.codeCaption))
                            .foregroundStyle(Palette.tertiaryInk)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                DiffStat(added: file.additions, removed: file.deletions)
                Image(systemName: "chevron.right")
                    .font(.glyph(.small, weight: .medium))
                    .foregroundStyle(Palette.tertiaryInk)
            }
            .padding(.leading, DiffFileTree.leadingInset(depth: depth))
            .padding(.trailing, DiffFileTree.rowLeadingPadding)
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(style.word) \(file.path), plus \(file.additions), minus \(file.deletions)")
        .contextMenu {
            if let mentionInChat, !file.isDeleted {
                Button("Add to chat", systemImage: "plus.bubble") {
                    mentionInChat.attach(file.path)
                }
            }
            Button("Copy path", systemImage: "doc.on.doc") {
                Clipboard.copy(URL(filePath: cwd).appending(path: file.path).path())
                toast?.show("Path copied")
            }
            Button("Copy relative path", systemImage: "doc.on.doc") {
                Clipboard.copy(file.path)
                toast?.show("Relative path copied")
            }
            if canDiscard {
                Button("Discard changes…", systemImage: "trash", role: .destructive, action: onDiscard)
            }
        }
    }

    private var fileName: String {
        file.path.split(separator: "/").last.map(String.init) ?? file.path
    }

    private var statusStyle: (letter: String, tint: Color, word: String) {
        if file.oldPath != nil { return ("R", Palette.unread, "Renamed") }
        if file.isNew { return ("A", Palette.diffAddedInk, "Added") }
        if file.isDeleted { return ("D", Palette.diffRemovedInk, "Deleted") }
        return ("M", Palette.warning, "Modified")
    }
}
#endif
