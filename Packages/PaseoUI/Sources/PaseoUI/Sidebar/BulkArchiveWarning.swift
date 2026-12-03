#if canImport(UIKit)
import Foundation
import PaseoStore

/// One worktree in a bulk archive that would lose work, with the row's name, its risk line and
/// whether a confirmed archive may force-remove it (only a dirty worktree does).
struct BulkArchiveRisk: Identifiable {
    /// The workspace id, also the risk's identity.
    let id: String
    let name: String
    let reason: String
    let force: Bool
}

/// The bulk archive confirmation's payload (SA15): the total selected and the worktrees that
/// need a warning. Upstream reuses the single-worktree copy when only one workspace is archived.
struct BulkArchiveWarning: Identifiable {
    let id = UUID()
    let workspaces: [WorkspaceDescriptor]
    let risks: [BulkArchiveRisk]

    var title: String {
        workspaces.count == 1 ? "Archive worktree?" : "Archive \(workspaces.count) workspaces?"
    }

    /// One line per risky worktree, prefixed with its name unless it is the only workspace.
    var message: String {
        let single = workspaces.count == 1
        return risks.map { risk in
            single ? risk.reason : "\(risk.name): \(risk.reason)"
        }
        .joined(separator: "\n")
    }
}
#endif
