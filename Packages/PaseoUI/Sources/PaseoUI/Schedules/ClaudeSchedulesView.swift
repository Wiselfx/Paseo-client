#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The Schedules sheet: `SheetScaffold` provides the header and the `NavigationStack`, so the
/// detail and editor pages push and swipe-back returns to the list. Backed by each host's
/// `SchedulesStore` (`session.schedules`); with more than one host the list merges every daemon's
/// rows and adds the upstream host filter and per-host failure banner. Schedules have no push
/// events, so the list polls while it is on screen and the app is active.
struct ClaudeSchedulesView: View {
    /// The daemons whose schedules the sheet lists. Today the app has one live session; a fleet
    /// passes one entry per connected saved host (SA47).
    let hosts: [SchedulesHost]

    /// What the editor opens with: nothing (a new schedule), or a stored schedule to edit. A
    /// heartbeat (`agent` target) edits only name, prompt, cadence and max runs. `hostID` routes
    /// the save and the editor's catalog to the daemon that owns the schedule.
    struct EditorSeed: Hashable, Identifiable {
        var hostID: String
        var stored: StoredSchedule?
        var isHeartbeat: Bool

        var id: String { "\(hostID):\(stored?.id ?? "new"):\(isHeartbeat)" }

        var title: String {
            guard stored != nil else { return "New schedule" }
            return isHeartbeat ? "Edit heartbeat" : "Edit schedule"
        }

        var scheduleId: String? { stored?.id }
    }

    /// A pushed page. The editor is presented as a sheet through `editorRequest` instead, because
    /// its triggers are buttons (menu items, the toolbar), not rows, and the sheet owns the
    /// unsaved-changes guard.
    enum Route: Hashable {
        case detail(hostID: String, scheduleId: String)
    }

    @State private var editorRequest: EditorSeed?
    /// `nil` is "All hosts"; the filter is hidden while only one host is listed.
    @State private var selectedHostID: String?
    /// Every connected daemon, injected by the app. With more than one live the sheet lists them
    /// all, the same fleet the All-hosts sidebar reads; nil in previews and tests.
    @Environment(\.hostFleet) private var hostFleet

    init(hosts: [SchedulesHost]) {
        self.hosts = hosts
    }

    /// The single-host sheet the app presents today, unchanged on screen.
    init(session: HostSession) {
        self.init(hosts: [SchedulesHost(session: session)])
    }

    /// The hosts the sheet lists: every live fleet host when more than one is connected, else
    /// the one the caller passed (the single-host screen renders exactly as before).
    private var listedHosts: [SchedulesHost] {
        guard let hostFleet, hostFleet.hasMultipleHosts else { return hosts }
        return hostFleet.orderedHosts.compactMap { host in
            guard let session = hostFleet.session(for: host.id) else { return nil }
            return SchedulesHost(
                id: host.id.uuidString, label: host.label, session: session,
                appearance: host.appearance)
        }
    }

    /// Hosts whose daemon granted `automation.manage`. The list and the New action use only
    /// these: opening the editor on a host that will reject the save is a dead end.
    private var activeHosts: [SchedulesHost] {
        listedHosts.filter { $0.session.schedules.isSupported }
    }

    /// A new schedule belongs to the host the filter names, or the first host under "All hosts".
    /// The form itself does not pick a host yet (SN7); with a fleet the filter is the choice.
    private var newScheduleHost: SchedulesHost? {
        if let selectedHostID, let selected = activeHosts.first(where: { $0.id == selectedHostID })
        {
            return selected
        }
        return activeHosts.first
    }

    var body: some View {
        // One snapshot per body pass: the fleet lookup builds a fresh array, and the list, its
        // route targets and the empty check all read the same hosts.
        let hosts = listedHosts
        SheetScaffold("Schedules", detents: .large) {
            // Any connected host renders the list; with none supported it says so. Only the New
            // action and its target are gated on `activeHosts`.
            if hosts.first != nil {
                SchedulesListPage(
                    hosts: hosts,
                    selectedHostID: $selectedHostID,
                    onNew: { hostID in
                        editorRequest = EditorSeed(hostID: hostID, stored: nil, isHeartbeat: false)
                    },
                    onEdit: { editorRequest = $0 })
                    .navigationDestination(for: Route.self) { route in
                        switch route {
                        case .detail(let hostID, let scheduleId):
                            if let host = hosts.first(where: { $0.id == hostID }) {
                                ScheduleDetailPage(
                                    session: host.session, scheduleId: scheduleId, hostID: hostID,
                                    onEdit: { editorRequest = $0 })
                            } else {
                                missingHostState
                            }
                        }
                    }
                    .sheet(item: $editorRequest) { seed in
                        editorPage(seed)
                    }
                    .toolbar {
                        if let newScheduleHost {
                            ToolbarItem(placement: .primaryAction) {
                                Button("New schedule", systemImage: "plus") {
                                    editorRequest = EditorSeed(
                                        hostID: newScheduleHost.id, stored: nil, isHeartbeat: false)
                                }
                                .accessibilityIdentifier("schedules.new")
                            }
                        }
                    }
            } else {
                EmptyState(
                    systemImage: "server.rack",
                    title: "No hosts connected",
                    message: "Connect a host to manage its schedules.")
            }
        }
    }

    @ViewBuilder private func editorPage(_ seed: EditorSeed) -> some View {
        if let host = listedHosts.first(where: { $0.id == seed.hostID }) {
            ScheduleEditorPage(session: host.session, seed: seed)
        } else {
            missingHostState
        }
    }

    /// A route outlived the host that produced it (a fleet disconnected): say so instead of
    /// pushing a page backed by the wrong daemon.
    private var missingHostState: some View {
        EmptyState(
            systemImage: "server.rack",
            title: "Host unavailable",
            message: "Reconnect to this host to open its schedule.")
    }
}
#endif
