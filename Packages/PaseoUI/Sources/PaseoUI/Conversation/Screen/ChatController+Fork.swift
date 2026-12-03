#if canImport(UIKit)
import Observation
import PaseoStore
import SwiftUI
import UIKit

extension ChatController {
    // MARK: Fork

    /// Forks into the chosen target and opens the new agent.
    func forkInto(_ target: ClaudeForkTarget, boundary: Int?) async {
        switch target {
        case .tab:
            await openForkedAgent(
                await store.forkConversation(fromBoundarySeq: boundary), toast: "Forked")
        case .workspace:
            guard let workspaceId = await createForkWorkspace() else { return }
            await openForkedAgent(
                await store.forkConversation(fromBoundarySeq: boundary, into: workspaceId),
                toast: "Forked")
        }
    }

    /// Creates the workspace "Fork in a new workspace" lands in, through the sidebar's create path.
    func createForkWorkspace() async -> String? {
        let directory = session.workspaceDirectory
        guard let agent = store.agent, let workspaceId = agent.workspaceId,
            let workspace = directory.workspace(id: workspaceId),
            let project = directory.projects.first(where: { $0.projectId == workspace.projectId })
        else {
            showToast("This agent is not in a workspace.")
            return nil
        }
        if !directory.supportsWorkspaceCreate {
            showToast("This host can't create worktree workspaces.")
            return nil
        }
        let base = forkBaseBranch(in: project)
        let branch = "workspace-\(Int(Date.now.timeIntervalSince1970))"
        let created = await directory.createWorkspace(
            in: project,
            source: .branchOff(
                baseRef: base.hasPrefix("refs/") ? base : "refs/heads/\(base)",
                branchName: branch, worktreeSlug: branch))
        guard let created else {
            if let failure = directory.actionError { showToast(failure) }
            return nil
        }
        return created.id
    }

    /// The branch a fork's worktree cuts from: the project's local checkout, else any branch.
    func forkBaseBranch(in project: WorkspaceProjectDescriptor) -> String {
        let workspaces = session.workspaceDirectory.workspaces.filter {
            $0.projectId == project.projectId
        }
        if let branch = workspaces.first(where: { $0.workspaceKind != .worktree && $0.branch != nil })?
            .branch
        {
            return branch
        }
        return workspaces.compactMap(\.branch).first ?? "main"
    }

    /// The tail every fork shares: surface the failure, refresh the sidebar, say what happened,
    /// open the new agent. An optional `draft` seeds its composer.
    func openForkedAgent(
        _ result: (agentId: String?, error: String?), toast: String, draft: String? = nil
    ) async {
        if let failure = result.error {
            showToast(failure)
            return
        }
        guard let newId = result.agentId else { return }
        await session.refreshAgents()
        if let draft { session.conversation(for: newId).draft = draft }
        showToast(toast)
        onForkAgent?(newId)
    }

}
#endif
