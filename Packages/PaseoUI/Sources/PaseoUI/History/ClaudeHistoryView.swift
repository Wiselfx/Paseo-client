#if canImport(UIKit)
import Foundation
import Observation
import PaseoStore
import SwiftUI

/// The History screen: every agent on the connected hosts — live and archived — grouped by day,
/// with a debounced title filter. With more than one host it adds the upstream host filter and a
/// per-host failure banner, so a list that loses one daemon never reads as a complete answer.
/// Row verbs follow PLAN §RH: Open, Rename…, Copy agent id, then the destructive verb.
struct ClaudeHistoryView: View {
    let hosts: [HistoryHost]
    let onClose: () -> Void
    /// Tap row → the sidebar dismisses this sheet and selects the agent on its own host.
    let onOpenAgent: (_ hostID: String, _ agentID: String) -> Void
    /// Tap row whose workspace is archived or gone → the shell inspects workspace recovery
    /// instead of opening a conversation the missing workspace cannot show. The shell renders one
    /// host at a time (the primary), so the callback carries the workspace id and the shell
    /// recovers on the host it is showing.
    let onRecoverWorkspace: (String) -> Void

    @Environment(\.toast) private var toast
    /// Every connected daemon, injected by the app. When more than one is connected the screen
    /// lists them all (the same fleet the All-hosts sidebar reads); nil in previews and tests.
    @Environment(\.hostFleet) private var hostFleet
    /// Routes a row from a non-primary host: switch that host primary, then open the agent.
    @Environment(\.hostSwitch) private var hostSwitch

    @State private var model = HistoryModel()
    @State private var searchText = ""
    /// `nil` is "All hosts"; the filter is hidden when only one host is connected.
    @State private var selectedHostID: String?
    @State private var renaming: Target?
    @State private var renameText = ""
    @State private var archiveTarget: Target?
    @State private var deleteTarget: Target?
    @State private var unarchivingRowID: String?

    init(
        hosts: [HistoryHost],
        onClose: @escaping () -> Void,
        onOpenAgent: @escaping (_ hostID: String, _ agentID: String) -> Void,
        onRecoverWorkspace: @escaping (String) -> Void = { _ in }
    ) {
        self.hosts = hosts
        self.onClose = onClose
        self.onOpenAgent = onOpenAgent
        self.onRecoverWorkspace = onRecoverWorkspace
    }

    /// The single-host screen the app uses today: no filter and no host label, exactly as before.
    init(
        session: HostSession,
        onClose: @escaping () -> Void,
        onOpenAgent: @escaping (String) -> Void,
        onRecoverWorkspace: @escaping (String) -> Void
    ) {
        self.init(
            hosts: [HistoryHost(session: session)], onClose: onClose,
            onOpenAgent: { _, agentID in onOpenAgent(agentID) },
            onRecoverWorkspace: onRecoverWorkspace)
    }

    /// An agent and the host that owns it. Mutation alerts need both, and the id must be
    /// host-qualified for `.alert(item:)` because agent ids can repeat across daemons.
    private struct Target: Identifiable, Sendable {
        let hostID: String
        let agent: AgentSnapshot
        var id: String { "\(hostID):\(agent.id)" }
    }

    var body: some View {
        // One snapshot per body pass: the fleet lookup builds a fresh array, and the filter,
        // task key and change key all read the same hosts.
        let hosts = listedHosts
        SheetScaffold("History", detents: .large, onClose: onClose) {
            VStack(spacing: 0) {
                HistorySearchField(text: $searchText)
                if hosts.count > 1 {
                    HistoryHostFilter(hosts: hosts, selection: $selectedHostID)
                        .padding(.horizontal, Space.lg)
                        .padding(.bottom, Space.sm)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                // A failed host is reported even while the others render, and even when the
                // query returns no rows. When every host the list answers for failed and none
                // has a row, the full error state below is the whole answer, so the banner would
                // only repeat it (upstream returns no `hostErrors` when no page survived).
                if !failedHosts.isEmpty && !showsFullErrorState {
                    HistoryHostErrorsBanner(hosts: failedHosts)
                }
                content
            }
        }
        // Hosts can arrive after the sheet opens (a background connection settling), and a
        // reconnect can replace a host's session while keeping its id, so key on both: load
        // every host that has not loaded yet whenever the set of sessions changes.
        .task(id: hosts.map { "\($0.id)#\(ObjectIdentifier($0.session))" }) {
            resetMissingHostFilter()
            rebuild()
            await loadIdleHosts()
        }
        // Rename and archive patch an entry in place, so the count and last id stay the same:
        // watch the entries themselves on every host.
        .onChange(of: hosts.map { $0.session.agentLifecycle.entries }) { rebuild() }
        .onChange(of: selectedHostID) { _, hostID in
            model.setHostFilter(hostID)
        }
        .task(id: searchText) {
            // 120 ms debounce: the filter runs on the precomputed keys only.
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            model.applyFilter(searchText)
        }
        .alert(
            "Rename agent",
            item: $renaming
        ) { target in
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Rename") {
                let next = renameText
                renaming = nil
                Task { await rename(target, to: next) }
            }
        } message: { _ in
            Text("Choose a short name for this agent.")
        }
        .confirmationDialog(
            "Archive agent?",
            item: $archiveTarget,
            titleVisibility: .visible
        ) { target in
            Button("Archive", role: .destructive) {
                archiveTarget = nil
                Task { await archive(target) }
            }
            Button("Cancel", role: .cancel) { archiveTarget = nil }
        } message: { _ in
            Text("This agent is still running. Archiving it will stop the agent.")
        }
        .confirmationDialog(
            "Delete agent?",
            item: $deleteTarget,
            titleVisibility: .visible
        ) { target in
            Button("Delete permanently", role: .destructive) {
                deleteTarget = nil
                Task { await delete(target) }
            }
            Button("Cancel", role: .cancel) { deleteTarget = nil }
        } message: { _ in
            Text("This removes its history for good.")
        }
    }

    // MARK: Host state

    /// The hosts the screen lists. The shell connects a background session per saved host, so
    /// with more than one live the picker and per-row host labels come from the fleet (appearance,
    /// live status and detected machine kind included). With one host the screen renders exactly
    /// the passed single-host entry, as before.
    private var usesFleetHosts: Bool { hostFleet?.hasMultipleHosts == true }

    private var listedHosts: [HistoryHost] {
        guard let hostFleet, hostFleet.hasMultipleHosts else { return hosts }
        return hostFleet.orderedHosts.compactMap { host in
            guard let session = hostFleet.session(for: host.id) else { return nil }
            return HistoryHost(
                id: host.id.uuidString, label: host.label, session: session,
                appearance: host.appearance)
        }
    }

    /// The hosts the current filter answers for. With one host selected, a failure on it is the
    /// whole answer, exactly as upstream scopes its query to `serverId`.
    private var visibleHosts: [HistoryHost] {
        guard let selectedHostID else { return listedHosts }
        return listedHosts.filter { $0.id == selectedHostID }
    }

    /// A host counts as failed when its first page failed, or when a later page failed while the
    /// store stayed `.ready` (`AgentLifecycleStore.loadMore` records the error without changing
    /// the phase). Without the second case a failed next page silently shrinks the list.
    private func didFail(_ host: HistoryHost) -> Bool {
        switch host.session.agentLifecycle.phase {
        case .failed:
            return true
        case .ready:
            return host.session.agentLifecycle.error?.isEmpty == false
        case .idle, .loading:
            return false
        }
    }

    private var failedHosts: [HistoryHost] {
        visibleHosts.filter { didFail($0) }
    }

    private var anyHostLoading: Bool {
        visibleHosts.contains { host in
            switch host.session.agentLifecycle.phase {
            case .idle, .loading: return true
            case .ready, .failed: return false
            }
        }
    }

    private var allHostsFailed: Bool {
        !visibleHosts.isEmpty && visibleHosts.allSatisfy { didFail($0) }
    }

    /// True when the full "Couldn't load agent history" state is on screen: every visible host
    /// failed and none has a row. The per-host banner is redundant then, and showing both was
    /// the one-host regression.
    private var showsFullErrorState: Bool {
        allHostsFailed && !model.hasRows(hostID: selectedHostID)
    }

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var emptyTitle: String {
        if isSearching { return "No sessions match" }
        if selectedHostID != nil { return "No sessions for this host" }
        return "No sessions yet"
    }

    private var emptyMessage: String {
        isSearching ? "Try a different title." : "Start one from the sidebar."
    }

    private var loadFailureMessage: String {
        if visibleHosts.count == 1,
            let message = failedHosts.first?.session.agentLifecycle.error,
            !message.isEmpty
        {
            return message
        }
        return "No connected hosts could load agent history"
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        // Scope the loading and failure states to the host the list answers for: rows from a
        // filtered-out host must not hide the selected host's failure behind an empty state.
        let hasRows = model.hasRows(hostID: selectedHostID)
        if !hasRows && anyHostLoading {
            LoadingState("Loading history…")
        } else if !hasRows && allHostsFailed {
            EmptyState(
                systemImage: "exclamationmark.circle",
                title: "Couldn't load agent history",
                message: loadFailureMessage,
                action: (title: "Try again", run: { Task { await reloadAll() } })
            )
        } else if model.isEmpty || model.groups.isEmpty {
            EmptyState(
                systemImage: "clock.arrow.2.circlepath",
                title: emptyTitle,
                message: emptyMessage
            )
        } else {
            historyList
        }
    }

    private var historyList: some View {
        PageList {
            ForEach(model.groups) { group in
                Section {
                    ForEach(group.rows) { row in
                        HistoryRow(
                            row: row,
                            isUnarchiving: unarchivingRowID == row.id,
                            onOpen: { requestOpen(row) },
                            onRename: { beginRename(row) },
                            onCopyResume: { copyResumeCommand(row.agent) },
                            onCopyID: { copyID(row.agent) },
                            onArchive: { requestArchive(row) },
                            onDelete: { deleteTarget = Target(hostID: row.hostID, agent: row.agent) }
                        )
                    }
                } header: {
                    Text(group.label)
                }
            }
            if visibleHosts.contains(where: { $0.session.agentLifecycle.hasMore }) {
                HistoryLoadMoreRow(
                    isLoading: visibleHosts.contains { $0.session.agentLifecycle.isLoadingMore },
                    action: loadMore)
            }
        }
        .refreshable { await reloadAll() }
    }

    // MARK: Actions

    /// A live row opens at once; an archived one shows the row's progress while it unarchives.
    /// A row whose workspace the hydrated directory no longer lists asks the host to recover the
    /// workspace instead. Checked before the row's own unarchive: workspace and agent archival are
    /// separate lifecycles, so a dead-end open must not clear the agent's archived state, and
    /// workspace recovery deliberately leaves agents archived until each is unarchived explicitly.
    private func requestOpen(_ row: HistoryModel.Row) {
        guard let targetHost = host(withID: row.hostID) else { return }
        if let workspaceId = recoverableWorkspaceId(row.agent.workspaceId, on: targetHost) {
            onRecoverWorkspace(workspaceId)
            return
        }
        guard row.archived else {
            openAgent(on: targetHost, agentID: row.agent.id)
            return
        }
        // The archived row stays on screen while it unarchives; a second tap must not start a
        // second unarchive for the same agent (or another archived row mid-flight).
        guard unarchivingRowID == nil else { return }
        unarchivingRowID = row.id
        Task {
            if await targetHost.session.agentLifecycle.unarchive(agentId: row.agent.id) {
                await targetHost.session.refreshAgents()
                unarchivingRowID = nil
                // Check again: the directory may not have been hydrated when the row was
                // tapped, so only now can "missing" mean archived rather than not loaded yet.
                if let workspaceId = recoverableWorkspaceId(row.agent.workspaceId, on: targetHost) {
                    onRecoverWorkspace(workspaceId)
                } else {
                    openAgent(on: targetHost, agentID: row.agent.id)
                }
            } else {
                unarchivingRowID = nil
                toast?.show(targetHost.session.agentLifecycle.actionError ?? "Couldn't open the agent.")
            }
        }
    }

    /// Opens a row's agent on its own host. A fleet row on another host switches that host
    /// primary first (the shell routes the agent link); the single-host case keeps the closure
    /// the app passes, exactly as before.
    private func openAgent(on host: HistoryHost, agentID: String) {
        guard usesFleetHosts, let id = UUID(uuidString: host.id), let hostSwitch else {
            onOpenAgent(host.id, agentID)
            return
        }
        onClose()
        hostSwitch.openAgent(id, agentID)
    }

    /// The workspace id to inspect recovery for, when the host's hydrated directory no longer
    /// lists the agent's workspace (archived or gone). Nil while the directory is still loading
    /// or the workspace is present, so ordinary row opening is unchanged.
    private func recoverableWorkspaceId(_ workspaceId: String?, on host: HistoryHost) -> String? {
        guard let workspaceId, host.session.workspaceDirectory.hasLoaded,
            host.session.workspaceDirectory.workspace(id: workspaceId) == nil
        else { return nil }
        return workspaceId
    }

    /// R6: confirm only while running; otherwise archive at once and offer Undo.
    private func requestArchive(_ row: HistoryModel.Row) {
        let target = Target(hostID: row.hostID, agent: row.agent)
        if row.agent.status == .running {
            archiveTarget = target
            return
        }
        Task { await archive(target) }
    }

    private func archive(_ target: Target) async {
        guard let targetHost = host(withID: target.hostID) else { return }
        guard await targetHost.session.agentLifecycle.archive(agentId: target.agent.id) else {
            toast?.show(targetHost.session.agentLifecycle.actionError ?? "Couldn't archive the agent.")
            return
        }
        await targetHost.session.refreshAgents()
        Haptics.light()
        toast?.show("Archived \(HistoryModel.title(for: target.agent))", undo: {
            Task {
                if await targetHost.session.agentLifecycle.unarchive(agentId: target.agent.id) {
                    await targetHost.session.refreshAgents()
                }
            }
        })
    }

    private func delete(_ target: Target) async {
        guard let targetHost = host(withID: target.hostID) else { return }
        guard await targetHost.session.agentLifecycle.delete(agentId: target.agent.id) else {
            toast?.show(targetHost.session.agentLifecycle.actionError ?? "Couldn't delete the agent.")
            return
        }
        await targetHost.session.refreshAgents()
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
        // Pages overlap the same way first pages do, so one slow host does not hold the others'
        // next page back.
        let lifecycles = visibleHosts.map { $0.session.agentLifecycle }.filter { $0.hasMore }
        Task {
            let tasks = lifecycles.map { lifecycle in
                Task { @MainActor in await lifecycle.loadMore() }
            }
            for task in tasks {
                await task.value
            }
            rebuild()
        }
    }

    /// A failed rename (empty name, network) says so, like archive and delete do.
    private func rename(_ target: Target, to name: String) async {
        guard let targetHost = host(withID: target.hostID) else { return }
        guard await targetHost.session.agentLifecycle.rename(agentId: target.agent.id, to: name) else {
            toast?.show(targetHost.session.agentLifecycle.actionError ?? "Couldn't rename the agent.")
            return
        }
    }

    private func beginRename(_ row: HistoryModel.Row) {
        renameText = row.title
        renaming = Target(hostID: row.hostID, agent: row.agent)
    }

    // MARK: Loading

    private func host(withID id: String) -> HistoryHost? {
        listedHosts.first { $0.id == id }
    }

    /// A selection that no longer names a connected host falls back to All hosts.
    private func resetMissingHostFilter() {
        guard let selectedHostID, !listedHosts.contains(where: { $0.id == selectedHostID })
        else { return }
        self.selectedHostID = nil
        model.setHostFilter(nil)
    }

    private func loadIdleHosts() async {
        let lifecycles = listedHosts.map { $0.session.agentLifecycle }.filter { $0.phase == .idle }
        await loadInParallel(lifecycles)
        rebuild()
    }

    private func reloadAll() async {
        // One slow or offline host must not hold the others' first page back.
        await loadInParallel(listedHosts.map { $0.session.agentLifecycle })
        rebuild()
    }

    private func loadInParallel(_ lifecycles: [AgentLifecycleStore]) async {
        // MainActor-isolated tasks: the history stores stay on the main actor, while the
        // requests themselves overlap so one slow host does not delay the rest.
        let tasks = lifecycles.map { lifecycle in
            Task { @MainActor in await lifecycle.load() }
        }
        for task in tasks {
            await task.value
        }
    }

    // MARK: Rebuild

    /// Feeds the model the values it needs; it does the parsing and grouping once.
    private func rebuild() {
        let inputs = listedHosts.map { host -> HistoryModel.HostInput in
            var workspaceTitles: [String: String] = [:]
            for workspace in host.session.workspaceDirectory.workspaces {
                let title = workspace.title?.trimmingCharacters(in: .whitespacesAndNewlines)
                workspaceTitles[workspace.id] = (title?.isEmpty == false ? title : nil)
                    ?? workspace.name
            }
            var providerLabels: [String: String] = [:]
            for provider in host.session.agentControl.providers {
                providerLabels[provider.provider] = provider.label ?? provider.provider
            }
            let catalog = host.session.agentControl
            return HistoryModel.HostInput(
                id: host.id,
                label: host.label,
                entries: host.session.agentLifecycle.entries,
                workspaceTitles: workspaceTitles,
                providerLabels: providerLabels,
                modelLabel: { provider, model in
                    catalog.models(forProvider: provider).first(where: { $0.id == model })?.label
                        ?? model
                })
        }
        model.rebuild(hosts: inputs)
    }
}
#endif
