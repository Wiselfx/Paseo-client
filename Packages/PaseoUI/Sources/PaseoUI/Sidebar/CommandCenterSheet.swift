#if canImport(UIKit)
import Foundation
import Observation
import PaseoStore
import SwiftUI
import UIKit

/// M9: the command center. A full-height search sheet over the sidebar: one field, grouped
/// results — Agents (live + archived), Workspaces, Projects, Files in the open workspace, and
/// Actions. Return opens the first/selected result; arrow keys on a hardware keyboard move the
/// highlight; an empty field shows recents. History, Schedules and Usage are always in Actions,
/// so hiding their sidebar rows never makes them unreachable (audit C #9).
struct CommandCenterSheet: View {
    let session: HostSession

    /// Opens the agent in the chat (the sidebar dismisses this sheet and selects it).
    let onOpenAgent: (String) -> Void
    /// A row named an agent whose workspace is archived or gone: the shell inspects recovery for
    /// it instead of opening a conversation the missing workspace cannot show.
    let onRecoverWorkspace: (String) -> Void
    /// Starts a session in the given workspace (the shell shows the new-session sheet).
    let onNewAgent: (WorkspaceDescriptor) -> Void
    /// Opens the New workspace sheet (replacing this sheet).
    let onNewWorkspace: () -> Void
    /// Opens Settings (replacing this sheet).
    let onOpenSettings: () -> Void
    /// Toggles the right-side workspace panel; nil hides the Toggle panel action.
    let onTogglePanel: (() -> Void)?
    /// Opens the Import session sheet; nil hides the action when the daemon lacks the feature.
    var onImportSession: (() -> Void)? = nil
    let onShowToast: (String) -> Void
    let onClose: () -> Void
    /// The agent open in the chat, if any; the Files group searches its workspace.
    let selectedAgentId: String?

    @Environment(\.hostSwitch) private var hostSwitch
    @Environment(\.toast) private var toast

    @State private var model = SearchModel()
    @State private var query = ""
    @FocusState private var fieldFocused: Bool
    @State private var selectedIndex = 0
    @State private var mentionIndex = MentionIndex()
    @State private var fileViewer: FileViewerTarget?
    /// A screen this sheet opened: History, Schedules and Usage are always reachable here.
    @State private var screen: Screen?
    @State private var hostExpanded = false
    /// The host's history search for the settled query, newest archive first. Empty without a
    /// query: the archived list is a search result, not a browsing surface (upstream SA20).
    @State private var archivedWorkspaces: [ArchivedWorkspace] = []
    /// The query those results answer, and whether the host matched it itself. A previous query's
    /// rows stand in while the next search runs, but must still match that query on their own.
    @State private var archivedQuery = ""
    @State private var archivedMatchedByHost = false
    /// The sidebar's grouping preference; the query-only Group row flips it.
    @AppStorage(SidebarNavKeys.groupBy) private var sidebarGrouping: SidebarGrouping = .project

    enum Screen: String, Identifiable {
        case history
        case schedules
        case usage

        var id: String { rawValue }
    }

    var body: some View {
        SheetScaffold("Search", detents: .large, onClose: onClose) {
            VStack(spacing: 0) {
                searchField
                resultsList
            }
        }
        .sheet(item: $fileViewer) { target in
            WorkspaceFileViewer(
                checkout: target.checkout, relPath: target.relPath,
                onBack: { fileViewer = nil }, backLabel: "Search")
        }
        .sheet(item: $screen) { screen in
            switch screen {
            case .history:
                ClaudeHistoryView(
                    session: session,
                    onClose: { self.screen = nil },
                    onOpenAgent: { agentId in
                        self.screen = nil
                        onOpenAgent(agentId)
                    },
                    onRecoverWorkspace: { workspaceId in
                        self.screen = nil
                        onRecoverWorkspace(workspaceId)
                    })
            case .schedules:
                ClaudeSchedulesView(session: session)
            case .usage:
                ClaudeUsageReportsSheet(session: session)
            }
        }
        .onAppear { refresh() }
        .task {
            fieldFocused = true
            if session.agentLifecycle.phase == .idle {
                await session.agentLifecycle.load()
            }
            if let agent = openAgentSnapshot {
                await loadCatalogIfNeeded(for: agent)
            }
            if let workspace = openWorkspace {
                let checkout = session.checkout(for: workspace)
                await mentionIndex.build(using: checkout.files)
            }
            refresh()
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
        }
        .task(id: query) {
            // 100 ms debounce, then the local rows update at once: agents, workspaces, projects,
            // files and actions are already in memory and must not wait on the host. Only the
            // archived results cross the network, and they arrive after the local rows (upstream's
            // history search adds its own 100 ms, not another local wait).
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            model.setQuery(query)
            selectedIndex = 0
            if trimmed.isEmpty {
                archivedWorkspaces = []
                archivedMatchedByHost = false
                archivedQuery = ""
                refresh()
            } else {
                refresh()
                let result = await searchArchivedWorkspaces(trimmed)
                guard !Task.isCancelled else { return }
                archivedWorkspaces = result.workspaces
                archivedMatchedByHost = result.matchedByHost
                archivedQuery = trimmed
                refresh()
            }
        }
        // By value, not by count: the model caches titles, dots and recency, which a rename or a
        // status change alters without changing a count.
        .onChange(of: session.agents) { refresh() }
        .onChange(of: session.agentLifecycle.entries) { refresh() }
        .onChange(of: session.workspaceDirectory.workspaces) { refresh() }
        .onChange(of: session.workspaceDirectory.projects) { refresh() }
        // The model, thinking and mode choices read the provider catalogue.
        .onChange(of: session.agentControl.providers) { refresh() }
    }

    // MARK: Field

    private var searchField: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "magnifyingglass")
                .font(.glyph(.regular))
                .foregroundStyle(Palette.secondaryInk)
            TextField("Search agents, workspaces, files, actions…", text: $query)
                .focused($fieldFocused)
                .font(.paseo(.callout))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit { activateSelection() }
                .onKeyPress(.downArrow) {
                    moveSelection(1)
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    moveSelection(-1)
                    return .handled
                }
                .onKeyPress(.escape) {
                    onClose()
                    return .handled
                }
                .accessibilityLabel("Search")
                .accessibilityIdentifier("search.query")
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.glyph(.regular))
                        .foregroundStyle(Palette.secondaryInk)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .background(Palette.chip, in: .capsule)
        .padding(.horizontal, Space.lg)
        .padding(.bottom, Space.sm)
        .accessibilityIdentifier("search.header")
    }

    // MARK: Results

    private var resultsList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if model.flatRows.isEmpty {
                    EmptyState(
                        systemImage: "magnifyingglass",
                        title: model.noResultsText
                    )
                    .padding(.vertical, 36)
                    .accessibilityIdentifier("search.noResults")
                } else {
                    ForEach(model.sections) { section in
                        Section {
                            ForEach(section.rows) { row in
                                SearchResultRow(
                                    row: row, isSelected: row.id == selectedRowID,
                                    hostExpanded: hostExpanded
                                ) {
                                    activate(row)
                                }
                            }
                        } header: {
                            SearchSectionHeader(title: section.header)
                        }
                    }
                }
            }
            .padding(.bottom, 18)
        }
        .scrollIndicators(.hidden)
    }

    /// The highlighted row's id, so a row compares one string instead of scanning the list.
    private var selectedRowID: String? {
        model.flatRows.indices.contains(selectedIndex)
            ? model.flatRows[selectedIndex].id : model.flatRows.first?.id
    }

    // MARK: Keyboard

    private func activateSelection() {
        guard !model.flatRows.isEmpty else { return }
        activate(model.flatRows[min(selectedIndex, model.flatRows.count - 1)])
    }

    private func moveSelection(_ delta: Int) {
        let count = model.flatRows.count
        guard count > 0 else { return }
        selectedIndex = min(max(selectedIndex + delta, 0), count - 1)
    }

    // MARK: Activation

    private func activate(_ row: SearchModel.Result) {
        selectedIndex = model.flatRows.firstIndex { $0.id == row.id } ?? selectedIndex
        switch row.kind {
        case .agent:
            guard let agent = row.agent else { return }
            openAgent(agent)
        case .workspace:
            if let archived = row.archivedWorkspace {
                openArchivedWorkspace(archived)
            } else if let workspace = row.workspace {
                openWorkspace(workspace)
            }
        case .project:
            if let workspace = row.workspace {
                openWorkspace(workspace)
            } else {
                onNewWorkspace()
            }
        case .file:
            guard let mentionRow = row.fileRow, let workspace = openWorkspace else { return }
            fileViewer = FileViewerTarget(
                checkout: session.checkout(for: workspace), relPath: mentionRow.path)
        case .action:
            guard let action = row.action else { return }
            run(action)
        case .hostEntry:
            guard let entry = row.hostEntry, let hostSwitch else { return }
            onClose()
            hostSwitch.switchTo(entry.id)
        case .choice:
            guard let choice = row.choice, let agentId = selectedAgentId else { return }
            // Already the current value: the pick is a no-op, but the palette still closes.
            if !row.choiceSelected { apply(choice, to: agentId) }
            onClose()
        case .grouping:
            if let target = row.groupingTarget { sidebarGrouping = target }
            onClose()
        }
    }

    /// Applies a model, thinking or mode pick to the open agent. The store sends the change and
    /// applies the daemon's accepted snapshot; a rejection surfaces as a toast.
    private func apply(_ choice: SearchModel.ChoiceAction, to agentId: String) {
        let store = session.conversation(for: agentId)
        Task {
            switch choice {
            case .model(let id): await store.setModel(id)
            case .thinking(let id): await store.setThinking(id)
            case .mode(let id): await store.setMode(id)
            }
            if let error = store.actionError { showToast(error) }
        }
    }

    /// A live agent opens at once; an archived one unarchives first, and a failure is a toast.
    /// An agent whose workspace the hydrated directory no longer lists asks the host to recover
    /// the workspace instead: opening it would dead-end, and workspace recovery deliberately
    /// leaves its agents archived until each is unarchived explicitly.
    private func openAgent(_ agent: AgentSnapshot) {
        if let workspaceId = recoverableWorkspaceId(agent.workspaceId) {
            onRecoverWorkspace(workspaceId)
            return
        }
        guard agent.archivedAt != nil else {
            onOpenAgent(agent.id)
            return
        }
        Task {
            if await session.agentLifecycle.unarchive(agentId: agent.id) {
                await session.refreshAgents()
                // The directory may have hydrated during the unarchive, so only now can
                // "missing" mean the workspace is gone rather than not loaded yet.
                if let workspaceId = recoverableWorkspaceId(agent.workspaceId) {
                    onRecoverWorkspace(workspaceId)
                } else {
                    onOpenAgent(agent.id)
                }
            } else {
                showToast(session.agentLifecycle.actionError ?? "Couldn't open the agent.")
            }
        }
    }

    /// The workspace id to inspect recovery for, when the hydrated directory no longer lists the
    /// agent's workspace (archived or gone). Nil when the directory is still loading or the
    /// workspace is present, so ordinary navigation is unchanged.
    private func recoverableWorkspaceId(_ workspaceId: String?) -> String? {
        guard let workspaceId, session.workspaceDirectory.hasLoaded,
            session.workspaceDirectory.workspace(id: workspaceId) == nil
        else { return nil }
        return workspaceId
    }

    /// The selected workspace's newest agent; an archived one unarchives first; none means a
    /// draft in that workspace (unchanged).
    private func openWorkspace(_ workspace: WorkspaceDescriptor) {
        let liveNewest = session.agents
            .filter { $0.workspaceId == workspace.id }
            .max { SearchModel.recency($0) < SearchModel.recency($1) }
        if let agent = liveNewest {
            onOpenAgent(agent.id)
            return
        }
        let archivedNewest = session.agentLifecycle.entries
            .filter { $0.workspaceId == workspace.id }
            .max { SearchModel.recency($0) < SearchModel.recency($1) }
        if let archived = archivedNewest {
            Task {
                if await openArchivedAgent(archived.id) {
                    return
                }
                showToast(session.agentLifecycle.actionError ?? "Couldn't open the agent.")
            }
            return
        }
        onNewAgent(workspace)
    }

    /// Unarchives an agent and opens it, false when the daemon refuses.
    @discardableResult
    private func openArchivedAgent(_ agentId: String) async -> Bool {
        guard await session.agentLifecycle.unarchive(agentId: agentId) else { return false }
        await session.refreshAgents()
        onOpenAgent(agentId)
        return true
    }

    /// Opens a workspace the user found in the archived results. A host that can restore it
    /// (`workspaceArchiveUndo`) does so first — that brings back the workspace record and the
    /// agents its archive took down — then opens its newest agent. A host that cannot, or a
    /// daemon that rejects the restore (a workspace it no longer knows), opens the newest agent
    /// directly as upstream does; the chat then offers recovery, instead of the row being a dead
    /// end.
    private func openArchivedWorkspace(_ archived: ArchivedWorkspace) {
        Task {
            let directory = session.workspaceDirectory
            var restoreError: String?
            if directory.supportsWorkspaceArchiveUndo {
                if await directory.restoreArchivedWorkspace(archived.workspaceId) {
                    await directory.reload()
                    await session.refreshAgents()
                    await session.agentLifecycle.load()
                    let refreshed = session.agentLifecycle.entries
                        .filter { $0.workspaceId == archived.workspaceId }
                        .max { SearchModel.recency($0) < SearchModel.recency($1) }
                    // The search page that found the workspace may not be the first history page
                    // the store reloads, so fall back to the agent the row carried.
                    guard let agentId = refreshed?.id ?? archived.agents.first?.id else {
                        return
                    }
                    if refreshed?.archivedAt != nil || refreshed == nil {
                        _ = await session.agentLifecycle.unarchive(agentId: agentId)
                        await session.refreshAgents()
                    }
                    onOpenAgent(agentId)
                    return
                }
                restoreError = directory.actionError
            }
            if let agent = archived.agents.first, await openArchivedAgent(agent.id) {
                return
            }
            showToast(restoreError ?? "Couldn't open the workspace.")
        }
    }

    /// The host's history search folded into archived workspaces. Upstream treats this as a host
    /// search only: a host that predates `agentHistorySearch`, or a failed query, contributes no
    /// archived rows (a local page would be stale and partial), so a query shows none.
    private func searchArchivedWorkspaces(
        _ query: String
    ) async -> (workspaces: [ArchivedWorkspace], matchedByHost: Bool) {
        guard session.serverInfo?.hasFeature("agentHistorySearch") == true,
            let result = await session.agentLifecycle.searchHistory(query)
        else { return ([], false) }
        let activeIds = Set(session.workspaceDirectory.workspaces.map(\.id))
        return (
            groupArchivedWorkspaces(
                entries: result.agents, placements: result.placements,
                activeWorkspaceIds: activeIds),
            true)
    }

    private func run(_ action: SearchModel.CommandAction) {
        switch action {
        case .newSession:
            if let workspace = openWorkspace {
                onNewAgent(workspace)
            } else {
                showToast("Open a workspace to start an agent.")
            }
        case .newWorkspace:
            onNewWorkspace()
        case .importSession:
            onImportSession?()
        case .openHistory:
            screen = .history
        case .openSchedules:
            screen = .schedules
        case .openUsage:
            screen = .usage
        case .openSettings:
            onOpenSettings()
        case .togglePanel:
            onTogglePanel?()
            onClose()
        case .switchHost:
            hostExpanded.toggle()
            refresh()
        }
    }

    // MARK: Inputs

    /// The agent open in the chat. It supplies the workspace to search and is the target of the
    /// model, thinking and mode choices.
    private var openAgentSnapshot: AgentSnapshot? {
        guard let selected = selectedAgentId else { return nil }
        return session.agents.first { $0.id == selected }
            ?? session.agentLifecycle.entries.first { $0.id == selected }
    }

    private var openWorkspace: WorkspaceDescriptor? {
        guard let agent = openAgentSnapshot, let workspaceId = agent.workspaceId else { return nil }
        return session.workspaceDirectory.workspace(id: workspaceId)
    }

    /// The catalogue behind the agent-control choices. The store holds a single scope, so reload
    /// when it was loaded for another workspace: a catalogue for the wrong `cwd` would offer the
    /// wrong models and modes. Upstream scopes the snapshot to `agent.cwd`
    /// (`composer/agent-controls/index.tsx`).
    private func loadCatalogIfNeeded(for agent: AgentSnapshot) async {
        let catalog = session.agentControl
        switch catalog.phase {
        case .idle, .failed:
            await catalog.loadCatalog(cwd: agent.cwd)
        case .loading, .ready:
            if catalog.catalogScopeCwd != agent.cwd {
                await catalog.loadCatalog(cwd: agent.cwd)
            }
        }
    }

    private var actionList: [SearchModel.CommandAction] {
        SearchModel.CommandAction.allCases.filter { action in
            switch action {
            case .togglePanel: onTogglePanel != nil
            case .switchHost: hostSwitch != nil
            case .importSession: onImportSession != nil
            // History, Schedules and Usage are always here, whatever the sidebar shows.
            case .newSession, .newWorkspace, .openHistory, .openSchedules, .openUsage,
                .openSettings:
                true
            }
        }
    }

    /// `ToastCenter` draws above the sheet; the sidebar's toast is the fallback outside the shell.
    private func showToast(_ text: String) {
        if let toast {
            toast.show(text)
        } else {
            onShowToast(text)
        }
    }

    /// One pass over the session's data into the model: dates, activity and dots are precomputed.
    private func refresh() {
        var providerLabels: [String: String] = [:]
        for provider in session.agentControl.providers {
            providerLabels[provider.provider] = provider.label ?? provider.provider
        }
        let choiceGroups: [SearchModel.ChoiceGroup]
        if let agent = openAgentSnapshot {
            choiceGroups = SearchModel.makeChoiceGroups(
                agent: agent, catalog: session.agentControl)
        } else {
            choiceGroups = []
        }
        model.update(
            agents: session.agents,
            workspaces: session.workspaceDirectory.workspaces,
            projects: session.workspaceDirectory.projects,
            archivedWorkspaces: archivedWorkspaces,
            archivedMatchedByHost: archivedMatchedByHost
                && archivedQuery == query.trimmingCharacters(in: .whitespacesAndNewlines),
            files: mentionIndex,
            isLoadingFiles: mentionIndex.isBuilding,
            actions: actionList,
            hostEntries: hostSwitch?.hosts ?? [],
            hostExpanded: hostExpanded,
            providerLabels: providerLabels,
            fileWorkspaceID: openWorkspace?.id,
            choiceGroups: choiceGroups,
            grouping: sidebarGrouping)
    }
}
#endif
