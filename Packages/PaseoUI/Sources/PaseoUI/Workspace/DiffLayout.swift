#if canImport(UIKit)
import Foundation

/// How the workspace diff lays its lines out: the familiar one-column view, or the old and new
/// sides side by side. Upstream's `workspace.git.diff.split` layout
/// (`packages/app/src/git/diff-pane.tsx`, `utils/diff-layout.ts`).
enum DiffLayout: String, Hashable, Sendable {
    case unified
    case split
}
#endif
