#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// What a row can do. One object per directory pass, shared by every row; rows compare equal
/// without it (the closures it reaches are the sidebar's stable `@State` and the shell's actions).
@MainActor
final class SidebarRowActions {
    private let sidebar: PaseoSidebar

    init(sidebar: PaseoSidebar) {
        self.sidebar = sidebar
    }

    /// Tapping a workspace opens its most recently active agent; the other agents are the header's
    /// tab chips. Opening also clears a manual unread mark.
    func open(_ workspace: WorkspaceDescriptor, firstAgentId: String?) {
        // The tap moves the drawer, so the shell owns the haptic (PLAN §RH).
        sidebar.clearManualUnread(workspace)
        guard let firstAgentId else {
            // No agent yet: a draft in this workspace, like Search (audit C #6).
            sidebar.onNewSession(workspace.id)
            return
        }
        sidebar.onSelectAgent(firstAgentId)
    }

    func newSession(_ workspace: WorkspaceDescriptor) { sidebar.onNewSession(workspace.id) }

    func rename(_ workspace: WorkspaceDescriptor) {
        sidebar.renameText = workspace.title ?? workspace.name
        sidebar.renamingWorkspace = workspace
    }

    func togglePinned(_ workspace: WorkspaceDescriptor) {
        let session = sidebar.session
        Task {
            let ok = await session.workspaceDirectory.setPinned(workspace.id, !workspace.isPinned)
            if ok {
                Haptics.light()
            } else {
                Haptics.failure()
                sidebar.showToast(session.workspaceDirectory.actionError ?? "Couldn't change the pin.")
            }
        }
    }

    func toggleUnread(_ workspace: WorkspaceDescriptor) {
        Haptics.selection()
        sidebar.toggleManualUnread(workspace)
    }

    func toggleLabel(_ label: WorkspaceLabelDefinition, on workspace: WorkspaceDescriptor) {
        Haptics.selection()
        sidebar.toggleLabel(label, on: workspace)
    }

    func newLabel(on workspace: WorkspaceDescriptor) { sidebar.sheet = .newLabel(workspace) }

    func copyPath(_ workspace: WorkspaceDescriptor) {
        Clipboard.copy(workspace.cwd)
        Haptics.light()
        sidebar.showToast("Path copied")
    }

    func copyBranch(_ branch: String) {
        Clipboard.copy(branch)
        Haptics.light()
        sidebar.showToast("Branch name copied")
    }

    /// Stops every running turn the workspace has (upstream's composer `Stop agent`, reached
    /// here from the row menu). One toast carries the first failure; the daemon's cancel event
    /// clears the dots as each turn settles.
    func stopAgents(_ agentIds: [String]) {
        guard !agentIds.isEmpty else { return }
        Haptics.light()
        let session = sidebar.session
        Task {
            // Cancelling serially waits out the daemon's grace period once per agent, so send
            // every cancel at once and report the first failure.
            var firstError: String?
            await withTaskGroup(of: String?.self) { group in
                for agentId in agentIds {
                    group.addTask { await session.cancelAgentTurn(agentId) }
                }
                for await error in group {
                    if firstError == nil, let error { firstError = error }
                }
            }
            if let firstError {
                Haptics.failure()
                sidebar.showToast(firstError)
            }
        }
    }

    func toggleHidden(_ workspace: WorkspaceDescriptor) {
        Haptics.selection()
        sidebar.toggleHiddenFromSidebar(workspace)
    }

    /// The row menu's "Select": begins multi-select with this workspace checked (SA15).
    func select(_ workspace: WorkspaceDescriptor) {
        Haptics.selection()
        sidebar.selection.enter(workspace.id)
    }

    /// A row tap while multi-selecting toggles its check; it never opens or archives.
    func toggleSelection(_ workspace: WorkspaceDescriptor) {
        // While the risk check owns the rows the toggle is a no-op; don't haptic for it.
        guard !sidebar.selection.isArchiving else { return }
        Haptics.selection()
        sidebar.selection.toggle(workspace.id)
    }

    func archive(_ workspace: WorkspaceDescriptor) {
        sidebar.archive.request(workspace, session: sidebar.session, toast: sidebar.toast)
    }
}
#endif
