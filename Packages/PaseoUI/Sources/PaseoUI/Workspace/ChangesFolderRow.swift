#if canImport(UIKit)
import Foundation
import SwiftUI

/// One directory in the Changes folder tree: a rotating chevron, the compressed folder name,
/// and the aggregate +/- of everything beneath it. Tapping folds or unfolds the subtree.
struct ChangesFolderRow: View {
    let dirPath: String
    let displayName: String
    let depth: Int
    let collapsed: Bool
    let additions: Int
    let deletions: Int
    /// The checkout's working directory, for "Copy path".
    let cwd: String
    let onToggle: () -> Void
    let onCollapse: () -> Void

    @Environment(\.toast) private var toast

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: Space.md) {
                Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                    .font(.glyph(.small, weight: .semibold))
                    .foregroundStyle(Palette.tertiaryInk)
                    .frame(
                        width: DiffFileTree.leadingGlyphWidth,
                        height: DiffFileTree.leadingGlyphWidth)
                Text(displayName)
                    .font(.paseo(.codeSmall))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: Space.sm)
                DiffStat(added: additions, removed: deletions)
            }
            .padding(.leading, DiffFileTree.leadingInset(depth: depth))
            .padding(.trailing, DiffFileTree.rowLeadingPadding)
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(displayName), folder")
        .accessibilityValue(collapsed ? "Collapsed" : "Expanded")
        .paseoFeedback(.selection, trigger: collapsed)
        .contextMenu {
            Button("Copy path", systemImage: "doc.on.doc") {
                Clipboard.copy(URL(filePath: cwd).appending(path: dirPath).path())
                toast?.show("Path copied")
            }
            Button("Copy relative path", systemImage: "doc.on.doc") {
                Clipboard.copy(dirPath)
                toast?.show("Relative path copied")
            }
            if !collapsed {
                // Upstream's folder menu offers collapse only; tapping the row expands again.
                Button("Collapse folder", systemImage: "chevron.right", action: onCollapse)
            }
        }
    }
}
#endif
