#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// SA47: the All-hosts list. With more than one connected daemon it shows every host's active
/// agents in one section, each row naming its host. Tapping a row makes that host primary and
/// routes the agent, so the composer always belongs to the agent's own daemon.
///
/// With a single host the view renders nothing: the directory below it is already the whole
/// fleet, and the single-host sidebar is unchanged.
///
/// Upstream: `packages/app/src/hooks/use-aggregated-agents.ts` (aggregate, running first),
/// `packages/app/src/hooks/sidebar-workspaces-view-model.ts:464` (show the host only when the
/// visible list spans more than one).
struct SidebarAllHostsAgents: View {
    @Environment(\.hostFleet) private var fleet
    @Environment(\.hostSwitch) private var hostSwitch

    var body: some View {
        let _ = PaseoPerf.body("SidebarAllHostsAgents")
        // A failed background host has no session, so `hasMultipleHosts` stays false while it is
        // the only thing to report; the section still has to show its status row. Agent rows,
        // though, need more than one connected host: with one session they are already in the
        // directory below, and repeating them here would show every agent twice.
        if let fleet, fleet.hasMultipleHosts || !fleet.connectionErrors.isEmpty {
            let multipleHosts = fleet.hasMultipleHosts
            let agents = multipleHosts ? fleet.aggregatedAgents : []
            let failed = fleet.failedHosts
            let _ = recordRows(agents)
            let _ = recordFailedRows(failed, fleet: fleet)
            // Its parent is already lazy, but this section can hold every agent of every host;
            // a row should not be built until it scrolls near the viewport.
            LazyVStack(alignment: .leading, spacing: 0) {
                SidebarSectionHeader(title: "All hosts")
                if multipleHosts && agents.isEmpty && failed.isEmpty {
                    Text("No active agents across your hosts.")
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.secondaryInk)
                        .padding(.vertical, 6)
                        .accessibilityIdentifier("sidebar.allHosts.empty")
                } else {
                    ForEach(agents) { row in
                        Button {
                            hostSwitch?.openAgent(row.hostID, row.agent.id)
                        } label: {
                            rowLabel(row)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(spokenLabel(for: row))
                        .accessibilityIdentifier("sidebar.allHosts.row.\(row.id)")
                    }
                    ForEach(failed) { host in
                        failedRow(host, message: fleet.connectionError(for: host.id))
                    }
                }
            }
        }
    }

    /// Hands the rows to the simulator harness when one is attached (nil in the app).
    @MainActor private func recordRows(_ agents: [AggregatedAgent]) {
        guard let sink = SidebarAllHostsProbe.renderedRows else { return }
        sink(
            agents.map { row in
                SidebarAllHostsProbe.Row(
                    hostID: row.hostID, agentID: row.agent.id, hostLabel: row.hostLabel
                ) {
                    hostSwitch?.openAgent(row.hostID, row.agent.id)
                }
            })
    }

    /// Hands the failed-host status rows to the simulator harness (nil in the app).
    @MainActor private func recordFailedRows(_ hosts: [FleetHost], fleet: HostFleet) {
        guard let sink = SidebarAllHostsProbe.renderedFailedRows else { return }
        sink(
            hosts.map { host in
                SidebarAllHostsProbe.FailedRow(
                    hostID: host.id, label: host.label,
                    message: fleet.connectionError(for: host.id))
            })
    }

    /// A host that could not be connected: the same status dot the app uses elsewhere, the host
    /// label and the reason. Not a button — there is no agent to open on it.
    private func failedRow(_ host: FleetHost, message: String?) -> some View {
        let reason = message ?? "Not connected"
        return HStack(spacing: Space.sm) {
            StatusDot(.failed)
            VStack(alignment: .leading, spacing: 1) {
                Text(host.label)
                    .font(.paseo(.body, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(reason)
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.secondaryInk)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: Space.sm)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(host.label), not connected, \(reason)")
        .accessibilityIdentifier("sidebar.allHosts.failed.\(host.id.uuidString)")
    }

    private func rowLabel(_ row: AggregatedAgent) -> some View {
        HStack(spacing: Space.sm) {
            StatusDot(dotState(for: row.agent))
            VStack(alignment: .leading, spacing: 1) {
                Text(row.agent.title ?? "Agent")
                    .font(.paseo(.body, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(subtitle(row))
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.secondaryInk)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: Space.sm)
        }
        .padding(.vertical, 6)
        .contentShape(.rect)
    }

    /// "Project · Host" when the daemon placed the agent, otherwise the host alone. The host is
    /// always present: with several machines connected it is what disambiguates the row.
    private func subtitle(_ row: AggregatedAgent) -> String {
        guard let project = row.projectName, !project.isEmpty else { return row.hostLabel }
        return "\(project) · \(row.hostLabel)"
    }

    private func spokenLabel(for row: AggregatedAgent) -> String {
        let title = row.agent.title ?? "Agent"
        // An empty project must not leave a stray separator before "on host".
        let project = row.projectName.flatMap { $0.isEmpty ? nil : "\($0), " } ?? ""
        return "\(title), \(project)on \(row.hostLabel)"
    }

    private func dotState(for agent: AgentSnapshot) -> StatusDot.State {
        if agent.requiresAttention == true { return .attention }
        switch agent.status {
        case .running: return .running
        case .error: return .failed
        default: return .idle
        }
    }
}
#endif
