#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The payload for the "Archive worktree?" destructive confirmation: the counts to show and
/// whether a confirmed archive may force-remove a dirty worktree.
struct WorktreeArchiveWarning {
    let workspace: WorkspaceDescriptor
    let risk: WorktreeArchiveRisk

    var message: String { risk.message }
}
#endif
