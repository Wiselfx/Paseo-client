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
        if let fleet, fleet.hasMultipleHosts {
            let agents = fleet.aggregatedAgents
            VStack(alignment: .leading, spacing: 0) {
                SidebarSectionHeader(title: "All hosts")
                if agents.isEmpty {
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
                        .accessibilityLabel(accessibilityLabel(row))
                        .accessibilityIdentifier("sidebar.allHosts.row.\(row.id)")
                    }
                }
            }
        }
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

    private func accessibilityLabel(_ row: AggregatedAgent) -> String {
        let title = row.agent.title ?? "Agent"
        let project = row.projectName.map { "\($0), " } ?? ""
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
