#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// The sheet that lists subagents. Managed rows (ordinary agents labelled with this parent,
/// `session.subagents(of:)`) open their conversation and can be detached or archived; provider
/// rows are read-only and open a timeline. "Archive finished subagents" hides every finished
/// provider row (app-side only, in memory — provider rows die with the provider session) and
/// archives every finished managed child on the daemon, one at a time.
struct ChatSubagentsSheet: View {
    let session: HostSession
    let parentAgentId: String
    let subagents: ConversationSubagents
    @Binding var hiddenIds: Set<String>
    /// Opens a managed subagent in the shell; the caller dismisses the sheet.
    var onOpenAgent: (String) -> Void

    @State private var pushTarget: ProviderSubagent?
    @State private var detachTarget: AgentSnapshot?
    @State private var detachingId: String?
    @State private var archiveTarget: AgentSnapshot?
    @State private var isArchiveConfirming = false
    @State private var archivingId: String?
    /// Children whose archive is in flight. Like upstream's pending archive keys, they leave the
    /// list at once and come back if the daemon rolls the archive back.
    @State private var pendingArchiveIds: Set<String> = []
    /// The last detach or archive failure, shown in the sheet's error line.
    @State private var actionError: String?
    @State private var archiveState: SubagentArchive.FinishedState = .idle
    /// The failed set a retry belongs to (upstream `failedSignature`); the retry row clears when
    /// the eligible rows change membership.
    @State private var failedSignature: String?

    /// Upstream `resolveSubagentLabel` (`subagents/detach-subagent.ts`): a blank title, or the
    /// "new agent" placeholder, names nothing, so the dialog says "This subagent".
    static func detachLabel(_ agent: AgentSnapshot) -> String {
        SubagentArchive.resolvedLabel(agent) ?? "This subagent"
    }

    /// Upstream gates Detach on `features.agentDetach` (`panels/agent-tracks.tsx:67`).
    private var canDetach: Bool {
        session.serverInfo?.hasFeature("agentDetach") == true
    }

    /// The managed children a bulk archive may still read. Pending rows are upstream's hidden
    /// pending archive keys: their archive already started, so they are not offered again.
    private var visibleManaged: [AgentSnapshot] {
        session.subagents(of: parentAgentId)
            .filter { !pendingArchiveIds.contains($0.id) }
    }

    var body: some View {
        // Derived once per pass: each is a filter (and `managed` a sort) the rows below would
        // otherwise repeat on every `ForEach` iteration.
        let items = subagents.items.filter { !hiddenIds.contains($0.id) }
        // Paseo-managed child agents, oldest first like upstream's track (`select.ts` sorts by
        // `createdAt`); they are ordinary agents, so they never appear in `subagents.items`.
        let managed = visibleManaged
            .sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        let finishedItems = items.filter(SubagentArchive.isFinished(provider:))
        let archivable = managed.filter(SubagentArchive.canArchive)
        let eligibleSignature = SubagentArchive.signature(
            providerIDs: finishedItems.map(\.id), managedIDs: archivable.map(\.id))
        let lastManagedID = managed.last?.id
        let lastItemID = items.last?.id
        SheetScaffold("Subagents", detents: .mediumLarge) {
            Group {
                if subagents.isLoading && items.isEmpty {
                    LoadingState()
                } else if items.isEmpty && managed.isEmpty && archiveState == .idle && archivingId == nil {
                    EmptyState(
                        systemImage: "person.2",
                        title: "No subagents",
                        message: "Subagents your provider runs for this agent appear here."
                    )
                    .padding(.horizontal, 40)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(managed) { agent in
                                ManagedSubagentRow(
                                    agent: agent, providerLabel: providerLabel(agent),
                                    canDetach: canDetach, isDetaching: detachingId == agent.id,
                                    actionsDisabled: archiveState.isArchiving
                                        || archivingId != nil,
                                    onOpen: onOpenAgent,
                                    onDetach: { detachTarget = agent },
                                    onArchive: { requestArchive(agent) })
                                if agent.id != lastManagedID || !items.isEmpty {
                                    ClaudeDivider().padding(.leading, 44)
                                }
                            }
                            ForEach(items) { item in
                                ProviderSubagentRow(item: item) { pushTarget = item }
                                if item.id != lastItemID {
                                    ClaudeDivider().padding(.leading, 44)
                                }
                            }
                            if let error = actionError ?? subagents.error {
                                InlineBanner(.failure, title: error)
                                    .padding(.horizontal, Space.lg)
                                    .padding(.vertical, 10)
                            }
                        }
                        .padding(.vertical, Space.xs)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !finishedItems.isEmpty || !archivable.isEmpty || archiveState != .idle {
                    SubagentArchiveFinishedBar(
                        state: archiveState, isDisabled: archivingId != nil
                    ) {
                        Task { await archiveFinished() }
                    }
                }
            }
            .navigationDestination(item: $pushTarget) { subagent in
                ChatSubagentTimelineView(
                    subagents: subagents, subagent: subagent)
            }
            .confirmationDialog(
                "Detach subagent?",
                item: $detachTarget,
                titleVisibility: .visible
            ) { agent in
                // Upstream's confirm is not destructive: detaching loses nothing.
                Button("Detach") {
                    detachTarget = nil
                    Task { await detach(agent) }
                }
                Button("Cancel", role: .cancel) { detachTarget = nil }
            } message: { agent in
                Text(
                    "\(Self.detachLabel(agent)) will leave this track and continue as a standalone agent."
                )
            }
            // The title varies with the child's state, so it is a runtime string, not a literal key.
            .confirmationDialog(
                archiveTarget.map(SubagentArchive.dialogTitle) ?? "Archive subagent?",
                isPresented: $isArchiveConfirming,
                titleVisibility: .visible
            ) {
                Button("Archive", role: .destructive) {
                    guard let agent = archiveTarget else { return }
                    Task { await archive(agent) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                if let agent = archiveTarget {
                    Text(SubagentArchive.dialogMessage(agent))
                }
            }
            // Dismissal clears the presented child; the action captured its own copy first.
            .onChange(of: isArchiveConfirming) { _, presented in
                if !presented { archiveTarget = nil }
            }
            .onChange(of: eligibleSignature) { _, signature in
                resetRetryIfEligibilityChanged(signature)
            }
            .task { await subagents.load() }
        }
    }

    private func providerLabel(_ agent: AgentSnapshot) -> String {
        session.agentControl.provider(agent.provider)?.label ?? agent.provider
    }

    /// Detach, then open the agent: upstream's `requestDetachSubagent` opens the detached agent
    /// and reports a failure through the toast. Here the failure lands in the sheet's error line.
    private func detach(_ agent: AgentSnapshot) async {
        detachingId = agent.id
        actionError = nil
        let detached = await session.agentLifecycle.detach(agentId: agent.id)
        detachingId = nil
        guard detached else {
            actionError = session.agentLifecycle.actionError ?? "The detach failed."
            return
        }
        // The label is gone on the daemon; refresh so the row leaves this list and the agent
        // list stops nesting it.
        await session.refreshAgents()
        Haptics.success()
        onOpenAgent(agent.id)
    }

    // MARK: Archive

    private func requestArchive(_ agent: AgentSnapshot) {
        archiveTarget = agent
        isArchiveConfirming = true
    }

    /// Upstream `requestArchiveSubagent`: confirm with the child's own copy, then archive it.
    /// A failure is reported in the sheet's error line, as detach does.
    private func archive(_ agent: AgentSnapshot) async {
        guard !archiveState.isArchiving, archivingId == nil else { return }
        archivingId = agent.id
        pendingArchiveIds.insert(agent.id)
        actionError = nil
        let archived = await session.agentLifecycle.archive(agentId: agent.id)
        archivingId = nil
        guard archived else {
            // The daemon rolled the archive back: show the row again.
            pendingArchiveIds.remove(agent.id)
            actionError = session.agentLifecycle.actionError ?? "The archive failed."
            return
        }
        // The push removes it; refresh so the row leaves this sheet without waiting for it.
        await session.refreshAgents()
        Haptics.success()
    }

    /// Upstream `archiveFinished`: dismiss finished provider rows (a local, infallible hide),
    /// then archive finished managed children sequentially. Each child is rechecked against the
    /// authoritative snapshot before its call, so one that resumed while the earlier archives ran
    /// is skipped instead of stopped.
    private func archiveFinished() async {
        guard !archiveState.isArchiving, archivingId == nil else { return }
        let visible = subagents.items.filter { !hiddenIds.contains($0.id) }
        let providerIDs = visible.filter(SubagentArchive.isFinished(provider:)).map(\.id)
        let managedIDs = visibleManaged
            .filter(SubagentArchive.canArchive)
            .map(\.id)
        let total = providerIDs.count + managedIDs.count
        guard total > 0 else { return }

        actionError = nil
        hiddenIds.formUnion(providerIDs)
        var completed = providerIDs.count
        archiveState = .archiving(completed: completed, total: total)

        var failed: [String] = []
        var archivedAny = false
        for id in managedIDs {
            // Read the snapshot again: status and background work can change mid-run.
            guard
                let agent = visibleManaged.first(where: { $0.id == id }),
                SubagentArchive.canArchive(agent)
            else {
                completed += 1
                archiveState = .archiving(completed: completed, total: total)
                continue
            }
            // The row leaves as its own archive starts (upstream's pending archive keys).
            pendingArchiveIds.insert(id)
            let archived = await session.agentLifecycle.archive(agentId: id)
            if archived {
                archivedAny = true
            } else {
                failed.append(id)
                pendingArchiveIds.remove(id)
            }
            completed += 1
            archiveState = .archiving(completed: completed, total: total)
        }
        // One refresh for the whole run: the archived children leave the list together, and the
        // failure check below reads snapshots the daemon has already settled.
        if archivedAny { await session.refreshAgents() }

        // Only a failure the daemon rolled back is retryable. A child that resumed, was archived
        // anyway, or vanished is not, so it must not hold the retry row open.
        let retryable = failed.filter { id in
            visibleManaged.first { $0.id == id }
                .map(SubagentArchive.canArchive) ?? false
        }
        if retryable.isEmpty {
            failedSignature = nil
            archiveState = .idle
        } else {
            failedSignature = SubagentArchive.signature(
                providerIDs: [], managedIDs: retryable)
            archiveState = .failed(failed: retryable.count, total: retryable.count)
        }
    }

    /// Upstream keeps a failed retry visible through status changes and reordering; only a
    /// change in which rows are eligible clears it (`archive-finished.ts:setRows`).
    private func resetRetryIfEligibilityChanged(_ signature: String) {
        guard case .failed = archiveState, failedSignature != signature else { return }
        failedSignature = nil
        archiveState = .idle
    }
}
#endif
