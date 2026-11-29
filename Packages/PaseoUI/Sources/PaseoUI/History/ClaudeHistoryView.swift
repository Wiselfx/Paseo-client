#if canImport(UIKit)
import Foundation
import Observation
import PaseoStore
import SwiftUI

/// The History screen: every agent on this host — live and archived — grouped by day, with a
/// debounced title filter. Row verbs follow PLAN §RH: Open, Rename…, Copy agent id, then the
/// destructive verb.
struct ClaudeHistoryView: View {
    let session: HostSession
    let onClose: () -> Void
    /// Tap row → the sidebar dismisses this sheet and selects the agent.
    let onOpenAgent: (String) -> Void
    /// Tap row whose workspace is archived or gone → the shell inspects workspace recovery
    /// instead of opening a conversation the missing workspace cannot show.
    let onRecoverWorkspace: (String) -> Void

    @Environment(\.toast) private var toast

    @State private var model = HistoryModel()
    @State private var searchText = ""
    @State private var renamingAgent: AgentSnapshot?
    @State private var renameText = ""
    @State private var agentPendingArchive: AgentSnapshot?
    @State private var agentPendingDelete: AgentSnapshot?
    @State private var unarchivingAgentID: String?

    private var lifecycle: AgentLifecycleStore { session.agentLifecycle }

    var body: some View {
        SheetScaffold("History", detents: .large, onClose: onClose) {
            VStack(spacing: 0) {
                HistorySearchField(text: $searchText)
                switch lifecycle.phase {
                case .idle, .loading:
                    LoadingState("Loading history…")
                case .failed(let message):
                    EmptyState(
                        systemImage: "exclamationmark.circle",
                        title: "Couldn't load agent history",
                        message: message,
                        action: (title: "Try again", run: { Task { await lifecycle.load(); rebuild() } })
                    )
                case .ready:
                    if model.isEmpty {
                        EmptyState(
                            systemImage: "clock.arrow.2.circlepath",
                            title: "No sessions yet",
                            message: "Start one from the sidebar."
                        )
                    } else if model.groups.isEmpty {
                        EmptyState(
                            systemImage: "clock.arrow.2.circlepath",
                            title: "No sessions match",
                            message: "Try a different title."
                        )
                    } else {
                        PageList {
                            ForEach(model.groups) { group in
                                Section {
                                    ForEach(group.rows) { row in
                                        HistoryRow(
                                            row: row,
                                            isUnarchiving: unarchivingAgentID == row.id,
                                            onOpen: { requestOpen(row) },
                                            onRename: { beginRename(row.agent) },
                                            onCopyResume: { copyResumeCommand(row.agent) },
                                            onCopyID: { copyID(row.agent) },
                                            onArchive: { requestArchive(row.agent) },
                                            onDelete: { agentPendingDelete = row.agent }
                                        )
                                    }
                                } header: {
                                    Text(group.label)
                                }
                            }
                            if lifecycle.hasMore {
                                HistoryLoadMoreRow(
                                    isLoading: lifecycle.isLoadingMore, action: loadMore)
                            }
                        }
                        .refreshable {
                            await lifecycle.load()
                            rebuild()
                        }
                    }
                }
            }
        }
        .task {
            rebuild()
            if lifecycle.phase == .idle {
                await lifecycle.load()
                rebuild()
            }
        }
        // Rename and archive patch an entry in place, so the count and last id stay the same:
        // watch the entries themselves.
        .onChange(of: lifecycle.entries) { rebuild() }
        .task(id: searchText) {
            // 120 ms debounce: the filter runs on the precomputed keys only.
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            model.applyFilter(searchText)
        }
        .alert(
            "Rename agent",
            item: $renamingAgent
        ) { _ in
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) { renamingAgent = nil }
            Button("Rename") {
                guard let agent = renamingAgent else { return }
                let next = renameText
                renamingAgent = nil
                Task { await rename(agent, to: next) }
            }
        } message: { _ in
            Text("Choose a short name for this agent.")
        }
        .confirmationDialog(
            "Archive agent?",
            item: $agentPendingArchive,
            titleVisibility: .visible
        ) { _ in
            Button("Archive", role: .destructive) {
                guard let agent = agentPendingArchive else { return }
                agentPendingArchive = nil
                Task { await archive(agent) }
            }
            Button("Cancel", role: .cancel) { agentPendingArchive = nil }
        } message: { _ in
            Text("This agent is still running. Archiving it will stop the agent.")
        }
        .confirmationDialog(
            "Delete agent?",
            item: $agentPendingDelete,
            titleVisibility: .visible
        ) { _ in
            Button("Delete permanently", role: .destructive) {
                guard let agent = agentPendingDelete else { return }
                agentPendingDelete = nil
                Task { await delete(agent) }
            }
            Button("Cancel", role: .cancel) { agentPendingDelete = nil }
        } message: { _ in
            Text("This removes its history for good.")
        }
    }

    // MARK: Actions

    /// A live row opens at once; an archived one shows the row's progress while it unarchives.
    /// A row whose workspace the hydrated directory no longer lists asks the host to recover the
    /// workspace instead. Checked before the row's own unarchive: workspace and agent archival are
    /// separate lifecycles, so a dead-end open must not clear the agent's archived state, and
    /// workspace recovery deliberately leaves agents archived until each is unarchived explicitly.
    private func requestOpen(_ row: HistoryModel.Row) {
        if let workspaceId = recoverableWorkspaceId(row.agent.workspaceId) {
            onRecoverWorkspace(workspaceId)
            return
        }
        guard row.archived else {
            onOpenAgent(row.id)
            return
        }
        unarchivingAgentID = row.id
        Task {
            if await lifecycle.unarchive(agentId: row.id) {
                await session.refreshAgents()
                unarchivingAgentID = nil
                // Check again: the directory may not have been hydrated when the row was
                // tapped, so only now can "missing" mean archived rather than not loaded yet.
                if let workspaceId = recoverableWorkspaceId(row.agent.workspaceId) {
                    onRecoverWorkspace(workspaceId)
                } else {
                    onOpenAgent(row.id)
                }
            } else {
                unarchivingAgentID = nil
                toast?.show(lifecycle.actionError ?? "Couldn't open the agent.")
            }
        }
    }

    /// The workspace id to inspect recovery for, when the hydrated directory no longer lists the
    /// agent's workspace (archived or gone). Nil while the directory is still loading or the
    /// workspace is present, so ordinary row opening is unchanged.
    private func recoverableWorkspaceId(_ workspaceId: String?) -> String? {
        guard let workspaceId, session.workspaceDirectory.hasLoaded,
            session.workspaceDirectory.workspace(id: workspaceId) == nil
        else { return nil }
        return workspaceId
    }

    /// R6: confirm only while running; otherwise archive at once and offer Undo.
    private func requestArchive(_ agent: AgentSnapshot) {
        if agent.status == .running {
            agentPendingArchive = agent
            return
        }
        Task { await archive(agent) }
    }

    private func archive(_ agent: AgentSnapshot) async {
        guard await lifecycle.archive(agentId: agent.id) else {
            toast?.show(lifecycle.actionError ?? "Couldn't archive the agent.")
            return
        }
        await session.refreshAgents()
        Haptics.light()
        toast?.show("Archived \(HistoryModel.title(for: agent))", undo: {
            Task {
                if await lifecycle.unarchive(agentId: agent.id) {
                    await session.refreshAgents()
                }
            }
        })
    }

    private func delete(_ agent: AgentSnapshot) async {
        guard await lifecycle.delete(agentId: agent.id) else {
            toast?.show(lifecycle.actionError ?? "Couldn't delete the agent.")
            return
        }
        await session.refreshAgents()
    }

    private func copyID(_ agent: AgentSnapshot) {
        Clipboard.copy(agent.id)
        toast?.show("Agent ID copied")
    }

    /// `Copy resume command`: the provider's own CLI command for this session, with upstream's
    /// two failure labels (missing session id vs. no command for the provider).
    private func copyResumeCommand(_ agent: AgentSnapshot) {
        agent.copyResumeCommand(in: toast)
    }

    private func loadMore() {
        Task {
            await lifecycle.loadMore()
            rebuild()
        }
    }

    /// A failed rename (empty name, network) says so, like archive and delete do.
    private func rename(_ agent: AgentSnapshot, to name: String) async {
        guard await lifecycle.rename(agentId: agent.id, to: name) else {
            toast?.show(lifecycle.actionError ?? "Couldn't rename the agent.")
            return
        }
    }

    private func beginRename(_ agent: AgentSnapshot) {
        renameText = HistoryModel.title(for: agent)
        renamingAgent = agent
    }

    // MARK: Rebuild

    /// Feeds the model the values it needs; it does the parsing and grouping once.
    private func rebuild() {
        var workspaceTitles: [String: String] = [:]
        for workspace in session.workspaceDirectory.workspaces {
            let title = workspace.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            workspaceTitles[workspace.id] = (title?.isEmpty == false ? title : nil)
                ?? workspace.name
        }
        var providerLabels: [String: String] = [:]
        for provider in session.agentControl.providers {
            providerLabels[provider.provider] = provider.label ?? provider.provider
        }
        let catalog = session.agentControl
        model.rebuild(
            entries: lifecycle.entries,
            workspaceTitles: workspaceTitles,
            providerLabels: providerLabels,
            modelLabel: { provider, model in
                catalog.models(forProvider: provider).first(where: { $0.id == model })?.label
                    ?? model
            })
    }
}
#endif
