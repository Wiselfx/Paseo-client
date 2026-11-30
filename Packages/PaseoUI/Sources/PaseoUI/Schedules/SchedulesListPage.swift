#if canImport(UIKit)
import PaseoStore
import SwiftUI

// MARK: - List page

/// The Schedules list: one row per schedule across every connected host, with the state pill and
/// the next run. A row pushes the detail page; the same verbs live in its context menu (PLAN §RH)
/// and Delete also swipes. With more than one host it adds the upstream "All hosts/<host>" filter
/// and a per-host failure banner, so a list that loses one daemon never reads as a complete answer.
/// The state filter (Active/Ended) narrows the merged rows on top of the host scope. No timer:
/// `.task` polls while the list is on screen, and only while the app is active.
struct SchedulesListPage: View {
    /// The daemons whose schedules the list merges. Schedule ids are unique only within a
    /// daemon, so every row is host-qualified.
    let hosts: [SchedulesHost]
    /// `nil` is "All hosts"; owned above so the toolbar's New targets the same host.
    @Binding var selectedHostID: String?
    let onNew: (String) -> Void
    /// Opens the editor for a stored schedule; the parent owns the single editor destination.
    let onEdit: (ClaudeSchedulesView.EditorSeed) -> Void

    /// A schedule and the daemon that owns it. Mutations and routes need both.
    struct Row: Identifiable {
        let hostID: String
        let hostLabel: String
        let summary: ScheduleSummary
        let knownAgentIds: Set<String>?
        var id: String { "\(hostID):\(summary.id)" }
    }

    /// Restarts the poll when the app's phase or the host set changes.
    struct PollKey: Equatable {
        let active: Bool
        let hostIDs: [String]
    }

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.toast) private var toast

    @State private var now = Date.now
    @State private var deleteRequest: Row?
    @State private var filter: ScheduleFilter = .active

    /// Hosts whose daemon granted `automation.manage`. A host without it contributes no rows and
    /// no loading state; only when none is supported does the sheet say so.
    private var activeHosts: [SchedulesHost] {
        hosts.filter { $0.session.schedules.isSupported }
    }

    /// Hosts that failed while the others still render. Upstream shows one banner line each.
    private var failedHosts: [SchedulesHost] {
        activeHosts.filter { host in
            if case .failed = host.session.schedules.phase { return true }
            return false
        }
    }

    private var allHostsFailed: Bool {
        !activeHosts.isEmpty && failedHosts.count == activeHosts.count
    }

    private var isLoading: Bool {
        activeHosts.contains { host in
            let phase = host.session.schedules.phase
            return phase == .idle || phase == .loading
        }
    }

    /// The first failed mutation among the hosts, for the banner. The stores clear it before the
    /// next mutation, so a success dismisses it without extra state.
    private var actionError: String? {
        for host in activeHosts {
            if let error = host.session.schedules.actionError { return error }
        }
        return nil
    }

    private var pollKey: PollKey {
        PollKey(active: scenePhase == .active, hostIDs: activeHosts.map(\.id))
    }

    /// A new schedule belongs to the host the filter names (only a supported host can be
    /// selected), or the first supported host under "All hosts". A daemon without
    /// `automation.manage` would reject the save, so it is never the target.
    private var newHostID: String? {
        if let selectedHostID, activeHosts.contains(where: { $0.id == selectedHostID }) {
            return selectedHostID
        }
        return activeHosts.first?.id
    }

    var body: some View {
        let rows = makeRows()
        let visibleRows = stateFiltered(filtered(rows))
        Group {
            if activeHosts.isEmpty {
                unsupportedState
            } else if rows.isEmpty && allHostsFailed {
                failedState
            } else if rows.isEmpty && isLoading {
                LoadingState()
            } else if rows.isEmpty {
                // A failed host is reported even with no rows: the empty state must not claim a
                // complete answer it lacks.
                emptyStateWithHostErrors
            } else {
                // Both filters stay on screen when they hide every row, so a filtered-empty list
                // is never a trap (upstream keeps the filter above the empty body).
                VStack(spacing: 0) {
                    if activeHosts.count > 1 {
                        ScheduleHostFilter(hosts: activeHosts, selection: $selectedHostID)
                            .padding(.horizontal, Space.lg)
                            .padding(.vertical, Space.sm)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    filterBar
                    if visibleRows.isEmpty {
                        filterEmptyState
                    } else {
                        list(visibleRows)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.background)
        .navigationTitle("Schedules")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: pollKey) {
            // Restarted on every scene phase or host change, so the loop never polls while the
            // app is inactive or in the background, and reloads at once when it becomes active.
            guard scenePhase == .active else { return }
            await poll()
        }
        .onChange(of: activeHosts.map(\.id)) { _, ids in
            // A host can disappear after a fleet reconnect; "All hosts" is the safe fallback.
            if let selectedHostID, !ids.contains(selectedHostID) {
                self.selectedHostID = nil
            }
        }
        .confirmationDialog(
            "Delete schedule?",
            item: $deleteRequest,
            titleVisibility: .visible
        ) { row in
            Button("Delete", role: .destructive) {
                Task { await delete(row) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Runs that already started finish, but no new runs will be created.")
        }
    }

    private var filterBar: some View {
        Picker("Filter", selection: $filter) {
            ForEach(ScheduleFilter.allCases) { option in
                Text(option.title).tag(option)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.sm)
        .background(Palette.background)
        .accessibilityIdentifier("schedules.filter")
    }

    /// The state filter hid every row. Keep any failed-host banner visible: an empty bucket must
    /// not read as a complete answer when one daemon did not answer.
    private var filterEmptyState: some View {
        Group {
            switch filter {
            case .active:
                emptyStateWithHostErrors
            case .ended:
                VStack(spacing: Space.md) {
                    if !failedHosts.isEmpty {
                        ScheduleHostErrorsBanner(hosts: failedHosts)
                            .padding(.horizontal, Space.lg)
                    }
                    EmptyState(systemImage: "clock", title: "No ended schedules")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func list(_ rows: [Row]) -> some View {
        List {
            // One failing host only matters beside another host's rows; alone it is the full
            // error state, exactly as before.
            if activeHosts.count > 1, !failedHosts.isEmpty {
                Section {
                    ScheduleHostErrorsBanner(hosts: failedHosts)
                        .panelRow(Palette.background)
                }
            }
            if let actionError {
                Section {
                    InlineBanner(.failure, title: actionError)
                        .panelRow(Palette.background)
                }
            }
            Section {
                ForEach(rows) { row in
                    ScheduleListRow(
                        hostID: row.hostID,
                        hostLabel: activeHosts.count > 1 ? row.hostLabel : nil,
                        summary: row.summary,
                        knownAgentIds: row.knownAgentIds,
                        now: now,
                        onSetPaused: { paused in Task { await setPaused(row, paused: paused) } },
                        onRunNow: { Task { await runNow(row) } },
                        onEdit: { Task { await edit(row) } },
                        onDelete: { deleteRequest = row })
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Palette.background)
        .refreshable { await refresh() }
    }

    // MARK: Rows

    /// One flat list across the hosts, newest first (upstream sorts by `createdAt` descending).
    /// The host prefix keeps identical ids from two daemons apart in `ForEach` and in the delete
    /// dialog.
    private func makeRows() -> [Row] {
        var built: [Row] = []
        for host in activeHosts {
            let store = host.session.schedules
            guard !store.schedules.isEmpty else { continue }
            let known = knownAgentIds(host)
            for summary in store.schedules {
                built.append(
                    Row(
                        hostID: host.id, hostLabel: host.label, summary: summary,
                        knownAgentIds: known))
            }
        }
        return built.sorted { left, right in
            let leftDate = PaseoDate.parse(left.summary.createdAt) ?? .distantPast
            let rightDate = PaseoDate.parse(right.summary.createdAt) ?? .distantPast
            if leftDate != rightDate { return leftDate > rightDate }
            return left.id > right.id
        }
    }

    /// Narrows the merged rows to one host, or leaves them all under "All hosts".
    private func filtered(_ rows: [Row]) -> [Row] {
        guard let selectedHostID else { return rows }
        return rows.filter { $0.hostID == selectedHostID }
    }

    /// Narrows the host-scoped rows to the selected Active/Ended bucket. The state is derived (it
    /// also consults each host's agent directory for agent targets), so an expiry crossing while
    /// the list polls moves a row between buckets.
    private func stateFiltered(_ rows: [Row]) -> [Row] {
        let selected = filter
        let current = now
        return rows.filter {
            selected.includes($0.summary.state(now: current, knownAgentIds: $0.knownAgentIds))
        }
    }

    /// Built once per host, and only when one of its schedules targets an agent: `state` consults
    /// it for those alone. The session answers nil until its agent directory has loaded, and
    /// includes archived agents — a heartbeat whose target was archived is not "gone".
    private func knownAgentIds(_ host: SchedulesHost) -> Set<String>? {
        guard
            host.session.schedules.schedules.contains(where: {
                if case .agent = $0.target { return true }
                return false
            })
        else { return nil }
        return host.session.knownAgentIdsIncludingArchived
    }

    private func schedulesStore(for hostID: String) -> SchedulesStore? {
        hosts.first(where: { $0.id == hostID })?.session.schedules
    }

    // MARK: Actions

    /// No push events for schedules: the captions tick every 5 s from the local `now`, and every
    /// host reloads every 30 s (minute-granularity data) plus on appear, pull-to-refresh and every
    /// mutation. The stores publish only on real change, so a quiet poll never re-evaluates rows.
    private func poll() async {
        var tick = 0
        while !Task.isCancelled {
            now = .now
            if tick % 6 == 0 { await refresh() }
            tick += 1
            try? await Task.sleep(for: .seconds(5))
        }
    }

    private func refresh() async {
        for host in activeHosts {
            await host.session.schedules.load()
            // Agent targets resolve against the archive-inclusive history as well as the live
            // directory, so an archived target is not marked gone. Load it once per visit for a
            // host that actually has agent targets.
            if host.session.agentLifecycle.phase == .idle,
                host.session.schedules.schedules.contains(where: {
                    if case .agent = $0.target { return true }
                    return false
                })
            {
                await host.session.agentLifecycle.load()
            }
        }
    }

    private func setPaused(_ row: Row, paused: Bool) async {
        guard let store = schedulesStore(for: row.hostID) else { return }
        let ok = paused ? await store.pause(row.summary.id) : await store.resume(row.summary.id)
        if ok {
            toast?.show(paused ? "Paused" : "Resumed")
        } else {
            toast?.show(store.actionError ?? "Couldn't update the schedule.")
        }
    }

    /// The editor needs the full record, so inspect first when this row has not been opened.
    private func edit(_ row: Row) async {
        guard let store = schedulesStore(for: row.hostID) else { return }
        let isHeartbeat = row.summary.target.agentId != nil
        if store.selected?.id != row.summary.id {
            _ = await store.inspect(row.summary.id)
        }
        guard let stored = store.selected, stored.id == row.summary.id else {
            toast?.show(store.actionError ?? "Still loading this schedule.")
            return
        }
        onEdit(
            ClaudeSchedulesView.EditorSeed(
                hostID: row.hostID, stored: stored, isHeartbeat: isHeartbeat))
    }

    private func runNow(_ row: Row) async {
        guard let store = schedulesStore(for: row.hostID) else { return }
        if await store.runOnce(row.summary.id) {
            toast?.show("Run started")
        } else {
            toast?.show(store.actionError ?? "Couldn't start a run.")
        }
        await store.load()
    }

    private func delete(_ row: Row) async {
        guard let store = schedulesStore(for: row.hostID) else { return }
        if await store.delete(row.summary.id) {
            toast?.show("Schedule deleted")
        } else {
            toast?.show(store.actionError ?? "Couldn't delete the schedule.")
        }
    }

    // MARK: States

    /// The empty body, with any failed hosts named above it: an empty list must not read as a
    /// complete answer when one daemon did not answer.
    private var emptyStateWithHostErrors: some View {
        VStack(spacing: Space.md) {
            if !failedHosts.isEmpty {
                ScheduleHostErrorsBanner(hosts: failedHosts)
                    .padding(.horizontal, Space.lg)
            }
            emptyState
        }
    }

    private var emptyState: some View {
        EmptyState(
            systemImage: "clock",
            title: emptyTitle,
            message: "Schedules run agents on a cadence.",
            action: (title: "New schedule", run: {
                if let newHostID { onNew(newHostID) }
            })
        )
        .accessibilityIdentifier("schedules.empty")
    }

    /// With a host filter on, "yet" would be wrong for a daemon that has no schedules while the
    /// others do.
    private var emptyTitle: String {
        selectedHostID == nil ? "No schedules yet" : "No schedules on this host"
    }

    private var unsupportedState: some View {
        EmptyState(
            systemImage: "clock",
            title: "Schedules aren't available on this host",
            message: "The host did not grant permission to manage schedules."
        )
    }

    private var failedState: some View {
        EmptyState(
            systemImage: "exclamationmark.triangle",
            title: failureTitle,
            message: nil,
            action: (title: "Try again", run: {
                Task { await refresh() }
            })
        )
    }

    /// The first daemon's message keeps the single-host screen exactly as it was; with a fleet,
    /// upstream names the aggregate failure instead.
    private var failureTitle: String {
        failedHosts.first?.session.schedules.error ?? "No connected hosts could load schedules"
    }
}
#endif
