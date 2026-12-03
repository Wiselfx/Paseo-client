#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Derived once per sidebar body evaluation (P5 finding #3): the workspace→agents and
/// workspace→last-activity tables. The directory and every row share one pass over
/// `session.agents` and one date parse per workspace instead of one scan/parse per row.
struct SidebarDerivations {
    let agentsByWorkspace: [String: [AgentSnapshot]]
    let activityDates: [String: Date]
    /// The workspaces the directory actually shows, resolved once with the shared filter keys.
    /// The host reconciles the selection against this set instead of re-running the predicate.
    let visibleIds: Set<String>
    /// One clock for the whole pass (row ages), the label catalog and the capability flags, read once
    /// instead of per row; `actions` is the one object every row shares.
    let now: Date
    let labelCatalog: [WorkspaceLabelDefinition]
    /// The active label-filter keys, parsed once for the whole pass instead of once per row.
    let labelFilterKeys: Set<String>
    /// The previous pass's status-entry dates (status grouping only).
    let statusActivity: SidebarStatusActivityCache
    /// The active project-filter ids, resolved against the projects the sidebar can see.
    let projectFilterKeys: Set<String>
    let supportsPinning: Bool
    let supportsLabels: Bool
    let actions: SidebarRowActions
}
extension PaseoSidebar {
    /// Builds the shared tables once per body evaluation. `activityDate` parses up to five
    /// ISO-8601 stamps per workspace; doing that per row (or per sort comparison) was the
    /// sidebar's hot path (P3/P5 finding #3).
    func sidebarDerivations() -> SidebarDerivations {
        var agentsByWorkspace: [String: [AgentSnapshot]] = [:]
        for agent in session.agents {
            guard let workspaceId = agent.workspaceId else { continue }
            agentsByWorkspace[workspaceId, default: []].append(agent)
        }
        var activityDates: [String: Date] = [:]
        for workspace in session.workspaceDirectory.workspaces {
            if let date = activityDate(for: workspace, agents: agentsByWorkspace[workspace.id] ?? []) {
                activityDates[workspace.id] = date
            }
        }
        let labelFilterKeys = Self.decodeLabelFilterKeys(labelFilter)
        let projectFilterKeys = Self.resolveProjectFilterIds(
            projectFilter,
            available: Set(session.workspaceDirectory.projects.map(\.projectId)))
        let visibleIds = Set(
            session.workspaceDirectory.workspaces.filter {
                isVisible($0)
                    && matchesLabelFilter($0, keys: labelFilterKeys)
                    && matchesProjectFilter($0, keys: projectFilterKeys)
            }.map(\.id))
        return SidebarDerivations(
            agentsByWorkspace: agentsByWorkspace, activityDates: activityDates,
            visibleIds: visibleIds,
            now: Date(), labelCatalog: session.labels.labels,
            labelFilterKeys: labelFilterKeys,
            statusActivity: statusActivity,
            projectFilterKeys: projectFilterKeys,
            supportsPinning: session.workspaceDirectory.supportsWorkspacePinning,
            supportsLabels: session.labels.supportsLabels,
            actions: SidebarRowActions(sidebar: self))
    }

    @ViewBuilder func directory(derivations: SidebarDerivations) -> some View {
        let pinned = pinnedWorkspaces(derivations: derivations)
        switch sidebarGrouping {
        case .project:
            groupedDirectory(
                groups: sortedGroups(session.workspaceDirectory.groups, derivations: derivations),
                pinned: pinned,
                derivations: derivations)
        case .status:
            statusDirectory(
                groups: statusGroups(derivations: derivations),
                pinned: pinned,
                derivations: derivations)
        case .date:
            dateDirectory(
                buckets: dateBuckets(derivations: derivations),
                pinned: pinned,
                derivations: derivations)
        }
    }

    @ViewBuilder func groupedDirectory(
        groups: [WorkspaceGroup], pinned: [WorkspaceDescriptor], derivations: SidebarDerivations
    ) -> some View {
        // A project filter is a membership test on the project, so a project filtered to
        // survives with no workspaces: its header is where the first workspace is created.
        let hasFilteredProjects = !derivations.projectFilterKeys.isEmpty && !groups.isEmpty
        let isEmpty =
            groups.allSatisfy { $0.workspaces.isEmpty } && pinned.isEmpty
            && preferences.hiddenWorkspaces.isEmpty && !hasFilteredProjects
        if isEmpty {
            emptyDirectoryState
        } else {
            // Lazy so a large project list mounts only the groups near the viewport; the
            // ForEach must be a direct child of the lazy stack to virtualize (P5 #3).
            LazyVStack(alignment: .leading, spacing: 0) {
                pinnedSection(pinned, derivations: derivations)
                ForEach(groups) { group in
                    projectRow(group)
                        .task(id: group.project.projectRootPath) {
                            await session.projectSetupProbe.check(repoRoot: group.project.projectRootPath)
                        }
                    SidebarRoll(expanded: !isCollapsed(group.id)) {
                        VStack(alignment: .leading, spacing: 0) {
                            let visibleIds = group.workspaces.map(\.id)
                            ForEach(group.workspaces) { workspace in
                                if sidebarSort == .manual && group.workspaces.count > 1 {
                                    SidebarReorderableWorkspaceRow(
                                        model: rowModel(workspace, derivations: derivations),
                                        actions: derivations.actions,
                                        visibleIds: visibleIds
                                    ) { draggedId, targetId, insertAfter in
                                        moveWorkspace(
                                            projectId: group.project.projectId,
                                            visibleIds: visibleIds,
                                            draggedId: draggedId,
                                            targetId: targetId,
                                            insertAfter: insertAfter)
                                    }
                                } else {
                                    workspaceRow(workspace, derivations: derivations)
                                }
                            }
                            worktreeSetupCallout(group)
                        }
                        // Animated reorder (active-first); None under Reduce Motion.
                        .animation(
                            Motion.settle.resolved(reduceMotion: reduceMotion),
                            value: group.workspaces.map(\.id))
                    }
                }
                trailingRows
            }
        }
    }

    @ViewBuilder func dateDirectory(
        buckets: [SidebarDateBucket], pinned: [WorkspaceDescriptor],
        derivations: SidebarDerivations
    ) -> some View {
        let visible = buckets.filter { !$0.workspaces.isEmpty }
        let isEmpty = visible.isEmpty && pinned.isEmpty && preferences.hiddenWorkspaces.isEmpty
        if isEmpty {
            emptyDirectoryState
        } else {
            // Lazy for the same reason as the project grouping (P5 #3).
            LazyVStack(alignment: .leading, spacing: 0) {
                pinnedSection(pinned, derivations: derivations)
                ForEach(visible) { bucket in
                    SidebarDateGroupHeader(
                        title: bucket.title, collapsed: isDateGroupCollapsed(bucket.id)
                    ) {
                        toggleDateGroupCollapsed(bucket.id)
                    }
                    SidebarRoll(expanded: !isDateGroupCollapsed(bucket.id)) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(bucket.workspaces) { workspace in
                                workspaceRow(workspace, derivations: derivations)
                            }
                        }
                        // Animated reorder (active-first); None under Reduce Motion.
                        .animation(
                            Motion.settle.resolved(reduceMotion: reduceMotion),
                            value: bucket.workspaces.map(\.id))
                    }
                }
                trailingRows
            }
        }
    }

    /// Status buckets in upstream's fixed order; each bucket is sorted by when its workspaces
    /// entered that status, never by the user's sort or "active first".
    @ViewBuilder func statusDirectory(
        groups: [SidebarStatusGroup], pinned: [WorkspaceDescriptor],
        derivations: SidebarDerivations
    ) -> some View {
        let visible = groups.filter { !$0.workspaces.isEmpty }
        let isEmpty = visible.isEmpty && pinned.isEmpty && preferences.hiddenWorkspaces.isEmpty
        if isEmpty {
            emptyDirectoryState
        } else {
            // Flattened into this lazy stack rather than nested in a per-bucket VStack: the
            // stack can then virtualize each row, so switching to Status does not build every
            // workspace in the Done bucket in one pass (P5 #3). A collapsed bucket keeps only
            // its header row.
            let rows = statusRows(groups: visible)
            LazyVStack(alignment: .leading, spacing: 0) {
                pinnedSection(pinned, derivations: derivations)
                ForEach(rows) { row in
                    switch row {
                    case .header(let group):
                        SidebarStatusGroupHeader(
                            bucket: group.bucket,
                            collapsed: isStatusGroupCollapsed(group.bucket)
                        ) {
                            toggleStatusGroupCollapsed(group.bucket)
                        }
                    case .workspace(let workspace):
                        workspaceRow(workspace, derivations: derivations)
                    }
                }
                // Animated reorder; None under Reduce Motion.
                .animation(
                    Motion.settle.resolved(reduceMotion: reduceMotion),
                    value: rows.map(\.id))
                trailingRows
            }
        }
    }

    /// The Status grouping as one row list for the outer lazy stack. Expanded buckets interleave
    /// their workspaces after their header; a collapsed bucket contributes only its header.
    func statusRows(groups: [SidebarStatusGroup]) -> [SidebarStatusListRow] {
        var rows: [SidebarStatusListRow] = []
        rows.reserveCapacity(groups.reduce(groups.count) { $0 + $1.workspaces.count })
        for group in groups {
            rows.append(.header(group))
            if !isStatusGroupCollapsed(group.bucket) {
                rows.append(contentsOf: group.workspaces.map { .workspace($0) })
            }
        }
        return rows
    }

    /// The Pinned section, shared by every grouping.
    @ViewBuilder func pinnedSection(
        _ pinned: [WorkspaceDescriptor], derivations: SidebarDerivations
    ) -> some View {
        if !pinned.isEmpty {
            SidebarSectionHeader(title: "Pinned")
            VStack(alignment: .leading, spacing: 0) {
                ForEach(pinned) { workspace in
                    workspaceRow(workspace, derivations: derivations)
                }
            }
            .animation(
                Motion.settle.resolved(reduceMotion: reduceMotion),
                value: pinned.map(\.id))
        }
    }

    /// Add project moved into the navigation rows above the directory (§2.3); the directory
    /// keeps only the hidden-workspaces disclosure.
    @ViewBuilder var trailingRows: some View {
        if !preferences.hiddenWorkspaces.isEmpty {
            SidebarHiddenWorkspacesRow(
                count: preferences.hiddenWorkspaces.count, showHidden: showHidden
            ) {
                showHidden.toggle()
            }
        }
    }

    var emptyDirectoryState: some View {
        let projectFilterActive = !Self.resolveProjectFilterIds(
            projectFilter,
            available: Set(session.workspaceDirectory.projects.map(\.projectId))
        ).isEmpty
        return SidebarEmptyDirectoryState(
            directory: session.workspaceDirectory,
            isFiltered: isLabelFilterActive || projectFilterActive,
            onClearFilters: {
                clearLabelFilter()
                clearProjectFilter()
            },
            onRetry: retryDirectory)
    }

    // MARK: Visibility and ordering

    /// Hidden rows show up only while the "Hidden workspaces" row is expanded.
    func isVisible(_ workspace: WorkspaceDescriptor) -> Bool {
        showHidden || !preferences.isHidden(workspace.id)
    }

    /// Persisted client-side set of hidden workspace ids (`paseo.sidebar.hiddenWorkspaces`).
    func isHiddenFromSidebar(_ workspace: WorkspaceDescriptor) -> Bool {
        preferences.isHidden(workspace.id)
    }

    func toggleHiddenFromSidebar(_ workspace: WorkspaceDescriptor) {
        preferences.toggleHidden(workspace.id)
    }

    /// Pinned workspaces, newest activity first.
    func pinnedWorkspaces(derivations: SidebarDerivations) -> [WorkspaceDescriptor] {
        sortedWorkspaces(
            session.workspaceDirectory.workspaces.filter {
                $0.isPinned && isVisible($0)
                    && matchesLabelFilter($0, keys: derivations.labelFilterKeys)
                    && matchesProjectFilter($0, keys: derivations.projectFilterKeys)
            },
            derivations: derivations)
    }

    /// A workspace counts as running when the daemon's own bucket says so, or any agent in it
    /// is running — the same signal the row's dot uses.
    func isRunningWorkspace(
        _ workspace: WorkspaceDescriptor, derivations: SidebarDerivations
    ) -> Bool {
        if workspace.status == .running { return true }
        return agents(in: workspace, derivations: derivations).contains { $0.status == .running }
    }

    /// Workspaces per the sidebar sort, keys computed once each.
    ///
    /// The activity key comes from the shared `activityDates` table (built once per body
    /// evaluation) instead of being recomputed per comparison (P3/P5 finding #3).
    func sortedWorkspaces(
        _ workspaces: [WorkspaceDescriptor], derivations: SidebarDerivations,
        projectId: String? = nil
    ) -> [WorkspaceDescriptor] {
        // Manual is meaningful only inside a project, where the drag lives. The pinned section
        // and the date buckets span projects, so they keep the automatic created order.
        if sidebarSort == .manual, let projectId {
            return manualOrder(workspaces, projectId: projectId)
        }
        let sorted: [WorkspaceDescriptor]
        switch sidebarSort {
        case .activity:
            sorted = workspaces
                .map { (workspace: $0, date: derivations.activityDates[$0.id]) }
                .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
                .map { $0.workspace }
        case .manual, .created:
            sorted = workspaces
                .map { (workspace: $0, date: createdDate($0)) }
                .sorted { left, right in
                    let l = left.date ?? .distantPast
                    let r = right.date ?? .distantPast
                    if l == r { return left.workspace.id > right.workspace.id }
                    return l > r
                }
                .map { $0.workspace }
        case .lastPrompt:
            // Upstream `workspaceSortTime`: the last human prompt, falling back to creation.
            sorted = workspaces
                .map { (workspace: $0, date: lastPromptDate($0)) }
                .sorted { left, right in
                    let l = left.date ?? .distantPast
                    let r = right.date ?? .distantPast
                    if l == r { return left.workspace.id < right.workspace.id }
                    return l > r
                }
                .map { $0.workspace }
        case .name:
            sorted = workspaces
                .map { (workspace: $0, title: workspaceTitle($0)) }
                .sorted {
                    $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
                }
                .map { $0.workspace }
        }
        // Active first: running workspaces float to the head, stable otherwise.
        guard activeFirst else { return sorted }
        var running: [WorkspaceDescriptor] = []
        var rest: [WorkspaceDescriptor] = []
        for workspace in sorted {
            if isRunningWorkspace(workspace, derivations: derivations) {
                running.append(workspace)
            } else {
                rest.append(workspace)
            }
        }
        return running + rest
    }

    /// The stored drag order for one project, with workspaces the order has not seen yet
    /// prepended, as upstream's `prependMissingOrderKeys` does. Nothing is written from a body
    /// evaluation: the order is persisted on the first drag.
    func manualOrder(
        _ workspaces: [WorkspaceDescriptor], projectId: String
    ) -> [WorkspaceDescriptor] {
        // Manual's baseline is creation date, upstream's automatic order before the stored
        // permutation is applied; unseen rows join it at the head.
        let baseline = workspaces
            .map { (workspace: $0, date: createdDate($0)) }
            .sorted { left, right in
                let l = left.date ?? .distantPast
                let r = right.date ?? .distantPast
                if l == r { return left.workspace.id > right.workspace.id }
                return l > r
            }
            .map(\.workspace.id)
        let stored = preferences.workspaceOrder(projectId: manualOrderScope(projectId))
        let byId = Dictionary(uniqueKeysWithValues: workspaces.map { ($0.id, $0) })
        return Self.manualOrderIds(baseline: baseline, stored: stored).compactMap { byId[$0] }
    }

    /// Upstream `prependMissingOrderKeys` then the stored permutation: workspaces the stored
    /// order has not seen yet join the head in baseline (creation) order, the stored order
    /// arranges the visible ones, and anything the baseline still holds closes the list. Pure so
    /// the semantics are unit-testable without a live sidebar.
    nonisolated static func manualOrderIds(baseline: [String], stored: [String]) -> [String] {
        let baselineIds = Set(baseline)
        let storedSet = Set(stored)
        let storedVisible = stored.filter { baselineIds.contains($0) }
        let missing = baseline.filter { !storedSet.contains($0) }
        var seen: Set<String> = []
        var order = (missing + storedVisible).filter { seen.insert($0).inserted }
        for id in baseline where !seen.contains(id) {
            order.append(id)
        }
        return order
    }

    /// Applies a drag inside a project: the visible order becomes `draggedId` moved before or
    /// after `targetId`, then the keys the visible list does not show keep their place after
    /// the visible ones, like upstream's `mergeWithRemainder`.
    func moveWorkspace(
        projectId: String, visibleIds: [String], draggedId: String, targetId: String,
        insertAfter: Bool
    ) {
        guard
            let reordered = Self.movedVisibleIds(
                visibleIds: visibleIds, draggedId: draggedId, targetId: targetId,
                insertAfter: insertAfter)
        else { return }
        let scope = manualOrderScope(projectId)
        let stored = preferences.workspaceOrder(projectId: scope)
        guard
            let next = Self.mergedManualOrder(
                stored: stored, visibleIds: visibleIds, reorderedVisibleIds: reordered),
            next != stored
        else { return }
        Haptics.selection()
        preferences.setWorkspaceOrder(projectId: scope, order: next)
    }

    /// The visible list with `draggedId` moved before or after `targetId`, or nil when the drop
    /// is not a move this list can make. Pure so the reorder can be tested headlessly.
    nonisolated static func movedVisibleIds(
        visibleIds: [String], draggedId: String, targetId: String, insertAfter: Bool
    ) -> [String]? {
        guard draggedId != targetId, let source = visibleIds.firstIndex(of: draggedId) else {
            return nil
        }
        var reordered = visibleIds
        reordered.remove(at: source)
        guard let target = reordered.firstIndex(of: targetId) else { return nil }
        reordered.insert(draggedId, at: insertAfter ? target + 1 : target)
        return reordered
    }

    /// Upstream's `mergeWithRemainder` behind its `hasVisibleOrderChanged` guard: a drop that
    /// leaves the on-screen order unchanged writes nothing, so keys for hidden or filtered rows
    /// keep their stored place and no haptic fires on a no-op drop.
    nonisolated static func mergedManualOrder(
        stored: [String], visibleIds: [String], reorderedVisibleIds: [String]
    ) -> [String]? {
        guard reorderedVisibleIds != visibleIds else { return nil }
        let visibleSet = Set(visibleIds)
        let remainder = stored.filter { !visibleSet.contains($0) }
        return reorderedVisibleIds + remainder
    }

    /// Manual order is per host and project: the same repo path can exist on two hosts, and a
    /// host switch must not overwrite the other host's arrangement.
    func manualOrderScope(_ projectId: String) -> String {
        guard let serverId = session.serverInfo?.serverId, !serverId.isEmpty else {
            return projectId
        }
        return "\(serverId):\(projectId)"
    }

    func createdDate(_ workspace: WorkspaceDescriptor) -> Date? {
        workspace.createdAt.flatMap(PaseoDate.parse)
    }

    /// The last human prompt on the workspace itself. Agents are deliberately not consulted:
    /// upstream's `lastPrompt` key is `workspace.lastUserMessageAt ?? createdAt`.
    func lastPromptDate(_ workspace: WorkspaceDescriptor) -> Date? {
        if let date = workspace.lastUserMessageAt.flatMap(PaseoDate.parse) { return date }
        return createdDate(workspace)
    }

    /// Date buckets per DSH `date-groups`: today, yesterday, weekday names for the last six
    /// days, then one `earlier` bucket for anything a week or more old. Same visible/label-
    /// filtered set as the project grouping; each bucket is sorted and floated (active-first).
    func dateBuckets(derivations: SidebarDerivations) -> [SidebarDateBucket] {
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: derivations.now)
        var byBucket: [String: [WorkspaceDescriptor]] = ["today": [], "yesterday": [], "earlier": []]
        for offset in 2...6 { byBucket["day-\(offset)"] = [] }
        let visible = session.workspaceDirectory.workspaces.filter {
            !$0.isPinned && isVisible($0)
                && matchesLabelFilter($0, keys: derivations.labelFilterKeys)
                && matchesProjectFilter($0, keys: derivations.projectFilterKeys)
        }
        for workspace in visible {
            let date = derivations.activityDates[workspace.id]
            let start = date.map { calendar.startOfDay(for: $0) }
            let offset = start.map {
                calendar.dateComponents([.day], from: $0, to: startOfToday).day ?? 999
            }
            let key: String
            switch offset {
            case .some(let days) where days <= 0: key = "today"
            case .some(1): key = "yesterday"
            case .some(let days) where (2...6).contains(days): key = "day-\(days)"
            default: key = "earlier"
            }
            byBucket[key, default: []].append(workspace)
        }
        var buckets: [SidebarDateBucket] = [
            SidebarDateBucket(
                id: "today", title: "Today",
                workspaces: sortedWorkspaces(byBucket["today"] ?? [], derivations: derivations)),
            SidebarDateBucket(
                id: "yesterday", title: "Yesterday",
                workspaces: sortedWorkspaces(byBucket["yesterday"] ?? [], derivations: derivations)),
        ]
        let symbols = calendar.weekdaySymbols
        for offset in 2...6 {
            let start = calendar.date(byAdding: .day, value: -offset, to: startOfToday) ?? startOfToday
            let weekdayIndex = calendar.component(.weekday, from: start) - 1
            let title = symbols.indices.contains(weekdayIndex) ? symbols[weekdayIndex] : "Earlier"
            buckets.append(
                SidebarDateBucket(
                    id: "day-\(offset)", title: title,
                    workspaces: sortedWorkspaces(
                        byBucket["day-\(offset)"] ?? [], derivations: derivations)))
        }
        buckets.append(
            SidebarDateBucket(
                id: "earlier", title: "Earlier",
                workspaces: sortedWorkspaces(byBucket["earlier"] ?? [], derivations: derivations)))
        return buckets
    }

    // MARK: Status grouping

    /// Workspaces per status bucket in upstream's fixed order, with empty buckets omitted. The
    /// visible, label-filtered set matches the other groupings; pinned rows have their own section.
    func statusGroups(derivations: SidebarDerivations) -> [SidebarStatusGroup] {
        var byBucket: [SidebarStatusBucket: [WorkspaceDescriptor]] = [:]
        for workspace in session.workspaceDirectory.workspaces
        where !workspace.isPinned && isVisible(workspace)
            && matchesLabelFilter(workspace, keys: derivations.labelFilterKeys)
            && matchesProjectFilter(workspace, keys: derivations.projectFilterKeys) {
            let kind = workspaceStatusKind(
                workspace, agents: agents(in: workspace, derivations: derivations))
            byBucket[SidebarStatusBucket(dotState: kind), default: []].append(workspace)
        }
        return SidebarStatusBucket.allCases.compactMap { bucket in
            guard let workspaces = byBucket[bucket], !workspaces.isEmpty else { return nil }
            return SidebarStatusGroup(
                bucket: bucket,
                workspaces: sortedStatusWorkspaces(
                    workspaces, bucket: bucket, derivations: derivations))
        }
    }

    /// Upstream `compareStatusRows`: newest status entry first with undated rows last, then
    /// project name, workspace name and id. The user's sort and "active first" do not apply —
    /// this grouping exists to show a fixed urgency order.
    func sortedStatusWorkspaces(
        _ workspaces: [WorkspaceDescriptor], bucket: SidebarStatusBucket,
        derivations: SidebarDerivations
    ) -> [WorkspaceDescriptor] {
        workspaces
            .map {
                (workspace: $0, date: statusEnteredDate($0, bucket: bucket, derivations: derivations))
            }
            .sorted { left, right in
                switch (left.date, right.date) {
                case let (leftDate?, rightDate?) where leftDate != rightDate:
                    return leftDate > rightDate
                case (.some, .none):
                    return true
                case (.none, .some):
                    return false
                default:
                    break
                }
                let projectOrder = workspaceProjectName(left.workspace)
                    .localizedCaseInsensitiveCompare(workspaceProjectName(right.workspace))
                if projectOrder != .orderedSame { return projectOrder == .orderedAscending }
                let nameOrder = workspaceTitle(left.workspace)
                    .localizedCaseInsensitiveCompare(workspaceTitle(right.workspace))
                if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
                return left.workspace.id < right.workspace.id
            }
            .map(\.workspace)
    }

    /// When the workspace entered the bucket it is grouped under. An agent-derived bucket takes
    /// the newest matching agent's stamp (see `agentStatusStamp`), like upstream's effective
    /// status; a quiet workspace keeps the daemon's `statusEnteredAt`. The date is frozen while
    /// the same agent stays in the same bucket, so a turn streaming `updatedAt` cannot re-sort
    /// the Working group (upstream `buildWorkspaceAgentActivityIndex`'s previous-pass reuse).
    func statusEnteredDate(
        _ workspace: WorkspaceDescriptor, bucket: SidebarStatusBucket,
        derivations: SidebarDerivations
    ) -> Date? {
        if bucket != .done,
            let entry = newestAgentStatusEntry(
                in: derivations.agentsByWorkspace[workspace.id] ?? [], bucket: bucket)
        {
            return derivations.statusActivity.enteredDate(
                workspaceId: workspace.id, bucket: bucket, agentId: entry.agentId,
                rawDate: entry.date)
        }
        // The workspace dates its own bucket; drop any remembered agent entry so a later
        // re-entry starts a fresh clock.
        derivations.statusActivity.enteredDate(
            workspaceId: workspace.id, bucket: bucket, agentId: nil, rawDate: nil)
        return workspace.statusEnteredAt.flatMap(PaseoDate.parse)
    }

    /// The newest agent carrying `bucket`, with the id that determined it.
    func newestAgentStatusEntry(
        in agents: [AgentSnapshot], bucket: SidebarStatusBucket
    ) -> (agentId: String, date: Date)? {
        var newest: (agentId: String, date: Date)?
        for agent in agents where bucket.carries(agent) {
            guard let stamp = agentStatusStamp(agent, bucket: bucket),
                let date = PaseoDate.parse(stamp)
            else { continue }
            if let current = newest {
                if date > current.date { newest = (agent.id, date) }
            } else {
                newest = (agent.id, date)
            }
        }
        return newest
    }

    /// When an agent entered `bucket`: an attention stamp is fixed when the attention was
    /// raised, and a running agent's turn start is fixed for the turn. `updatedAt` advances as a
    /// turn streams, so it is only the fallback.
    func agentStatusStamp(_ agent: AgentSnapshot, bucket: SidebarStatusBucket) -> String? {
        if let attention = agent.attentionTimestamp, !attention.isEmpty { return attention }
        if bucket == .working, let startedAt = agent.activeTurn?.startedAt, !startedAt.isEmpty {
            return startedAt
        }
        return agent.updatedAt
    }

    /// A workspace's project, using the same custom-name override as the project headers.
    func workspaceProjectName(_ workspace: WorkspaceDescriptor) -> String {
        workspace.projectCustomName ?? workspace.projectDisplayName
    }

    // MARK: Status-group collapse (persisted, like projects and dates)

    func isStatusGroupCollapsed(_ bucket: SidebarStatusBucket) -> Bool {
        preferences.isStatusGroupCollapsed(bucket)
    }

    func toggleStatusGroupCollapsed(_ bucket: SidebarStatusBucket) {
        preferences.toggleStatusGroupCollapsed(bucket)
    }

    // MARK: Date-group collapse (persisted, like projects)

    func isDateGroupCollapsed(_ id: String) -> Bool {
        preferences.isDateGroupCollapsed(id)
    }

    func toggleDateGroupCollapsed(_ id: String) {
        preferences.toggleDateGroupCollapsed(id)
    }

    // MARK: Manual unread marks (persisted locally, DSH `manual-unread`)

    func isManuallyUnread(_ workspace: WorkspaceDescriptor) -> Bool {
        preferences.isUnread(workspace.id)
    }

    func toggleManualUnread(_ workspace: WorkspaceDescriptor) {
        preferences.toggleUnread(workspace.id)
    }

    /// Cleared when the workspace is opened.
    func clearManualUnread(_ workspace: WorkspaceDescriptor) {
        preferences.clearUnread(workspace.id)
    }

    /// Workspaces within a project per the sidebar sort; projects ordered by their newest
    /// workspace (max of the sidebar sort key), name-sorted in "Name" and "Manual" modes so a
    /// header never jumps while the user arranges its rows. Pinned workspaces live in their own
    /// section and are excluded here, as are hidden rows and filtered-out projects.
    ///
    /// The group's sort date is computed once per group, not once per comparison (P3 — see
    /// `sortedWorkspaces`).
    func sortedGroups(
        _ groups: [WorkspaceGroup], derivations: SidebarDerivations
    ) -> [WorkspaceGroup] {
        // The project filter is a membership test on the project itself, so a filtered-to
        // project stays even when it has no workspaces left.
        let filteredGroups =
            derivations.projectFilterKeys.isEmpty
            ? groups
            : groups.filter { derivations.projectFilterKeys.contains($0.project.projectId) }
        return filteredGroups
            .map { group in
                let workspaces = sortedWorkspaces(
                    group.workspaces.filter {
                        !$0.isPinned && isVisible($0)
                            && matchesLabelFilter($0, keys: derivations.labelFilterKeys)
                    },
                    derivations: derivations,
                    projectId: group.project.projectId)
                return (
                    group: WorkspaceGroup(project: group.project, workspaces: workspaces),
                    date: workspaces.compactMap {
                        groupSortDate($0, derivations: derivations)
                    }.max()
                )
            }
            .sorted { left, right in
                // Manual order is stable alphabetically by project; a drag never reorders
                // projects, so a new activity date must not make a header jump.
                if sidebarSort == .name || sidebarSort == .manual {
                    return left.group.project.projectDisplayName.localizedCaseInsensitiveCompare(
                        right.group.project.projectDisplayName) == .orderedAscending
                }
                let leftDate = left.date ?? .distantPast
                let rightDate = right.date ?? .distantPast
                if leftDate != rightDate { return leftDate > rightDate }
                return left.group.project.projectDisplayName.localizedCaseInsensitiveCompare(
                    right.group.project.projectDisplayName) == .orderedAscending
            }
            .map { $0.group }
    }

    func groupSortDate(
        _ workspace: WorkspaceDescriptor, derivations: SidebarDerivations
    ) -> Date? {
        switch sidebarSort {
        case .created, .manual: createdDate(workspace)
        case .lastPrompt: lastPromptDate(workspace)
        case .activity, .name: derivations.activityDates[workspace.id]
        }
    }

    /// Last activity for a workspace: the newest of its agents' `updatedAt`/`lastUserMessageAt`,
    /// else the workspace's own `activityAt`/`lastUserMessageAt`/`createdAt`. Callers pass the
    /// precomputed agent list from `SidebarDerivations` (P5 finding #3).
    ///
    /// A running agent contributes only its `lastUserMessageAt`: `updatedAt` advances on every
    /// streamed delta, and reading it while a turn runs made the default activity sort reorder
    /// project groups and rows under the person's finger (P11). The row already floats because
    /// it is running; its position changes only when the turn settles.
    func activityDate(
        for workspace: WorkspaceDescriptor, agents: [AgentSnapshot]
    ) -> Date? {
        var best: Date?
        for agent in agents {
            let isRunning = agent.activeTurn != nil || agent.status == .running
            let stamps =
                isRunning
                ? [agent.lastUserMessageAt]
                : [agent.updatedAt, agent.lastUserMessageAt]
            for stamp in stamps {
                guard let stamp, let date = PaseoDate.parse(stamp) else { continue }
                best = max(best ?? date, date)
            }
        }
        if let best { return best }
        for stamp in [workspace.activityAt, workspace.lastUserMessageAt, workspace.createdAt] {
            if let stamp, let date = PaseoDate.parse(stamp) { return date }
        }
        return nil
    }
}
#endif
