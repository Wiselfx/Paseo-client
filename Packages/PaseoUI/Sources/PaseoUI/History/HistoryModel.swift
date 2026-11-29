#if canImport(UIKit)
import Foundation
import Observation
import PaseoStore
import SwiftUI

/// The History screen's data: one pass over every connected host's lifecycle entries, dates
/// parsed once, and the title and host filters applied to those precomputed rows (PLAN §RE, R-1).
/// The view rebuilds it when a host's entries change and when the debounced query or the host
/// filter changes.
@MainActor @Observable final class HistoryModel {
    struct Row: Identifiable, Equatable, Sendable {
        /// Host-qualified identity (`"<host id>:<agent id>"`). Agent ids are unique only within
        /// a daemon, so a bare agent id is never assumed unique across hosts.
        let id: String
        let hostID: String
        let hostLabel: String
        let agent: AgentSnapshot
        let title: String
        let subtitle: String
        let date: Date?
        let archived: Bool

        /// The agent's own id, for history mutations and opening. Never use `id` for those.
        var agentID: String { agent.id }
    }

    struct Group: Identifiable, Equatable {
        var id: String { label }
        let label: String
        let rows: [Row]
    }

    /// One host's slice of the screen: its entries and the names needed to build subtitles.
    struct HostInput {
        let id: String
        let label: String
        let entries: [AgentSnapshot]
        let workspaceTitles: [String: String]
        let providerLabels: [String: String]
        let modelLabel: (String, String) -> String
    }

    /// Every row, newest first, unfiltered.
    private var rows: [Row] = []
    private(set) var groups: [Group] = []
    /// The query the current groups were filtered with, so a rebuild keeps the filter.
    private var query = ""
    /// The selected host id; `nil` is "All hosts".
    private var hostFilter: String?

    init() {}

    /// Rebuilds the rows for every host and re-applies the current filters.
    func rebuild(hosts: [HostInput]) {
        var built: [Row] = []
        built.reserveCapacity(hosts.reduce(0) { $0 + $1.entries.count })
        // With one host the row is unchanged: no host label in the subtitle. Upstream shows a
        // host column only once the visible set spans more than one host.
        let showsHost = hosts.count > 1
        for host in hosts {
            for agent in host.entries {
                let title = Self.title(for: agent)
                var parts: [String] = []
                if showsHost {
                    parts.append(host.label)
                }
                if let workspaceId = agent.workspaceId, let workspace = host.workspaceTitles[workspaceId] {
                    parts.append(workspace)
                }
                parts.append(host.providerLabels[agent.provider] ?? agent.provider)
                if let model = agent.model {
                    parts.append(host.modelLabel(agent.provider, model))
                }
                let stamp = agent.lastUserMessageAt ?? agent.updatedAt
                built.append(
                    Row(
                        id: "\(host.id):\(agent.id)",
                        hostID: host.id,
                        hostLabel: host.label,
                        agent: agent,
                        title: title,
                        subtitle: parts.joined(separator: " · "),
                        date: PaseoDate.parse(stamp),
                        archived: agent.archivedAt != nil
                    ))
            }
        }
        // Newest first across hosts, like upstream's `sortByLatestActivity`. Ties break on the
        // host-qualified id so the order is stable when two hosts share an agent id.
        built.sort { left, right in
            switch (left.date, right.date) {
            case let (leftDate?, rightDate?) where leftDate != rightDate:
                return leftDate > rightDate
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                return left.id < right.id
            }
        }
        rows = built
        applyFilter(query)
    }

    /// Narrows the rows to one host, or to all hosts with `nil`.
    func setHostFilter(_ hostID: String?) {
        hostFilter = hostID
        applyFilter(query)
    }

    /// Filters the precomputed rows by host and title, then regroups them by day. Searching
    /// filters the chronological history without changing its date buckets (upstream
    /// `sessions-screen.tsx`).
    func applyFilter(_ text: String) {
        query = text
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var matched = hostFilter.map { hostID in rows.filter { $0.hostID == hostID } } ?? rows
        if !trimmed.isEmpty {
            matched = matched.filter { $0.title.localizedStandardContains(trimmed) }
        }
        var today: [Row] = []
        var yesterday: [Row] = []
        var earlier: [Row] = []
        let calendar = Calendar.current
        let reference = Date(timeIntervalSince1970: 0)
        for row in matched {
            let date = row.date ?? reference
            if calendar.isDateInToday(date) {
                today.append(row)
            } else if calendar.isDateInYesterday(date) {
                yesterday.append(row)
            } else {
                earlier.append(row)
            }
        }
        groups = [
            Group(label: "Today", rows: today),
            Group(label: "Yesterday", rows: yesterday),
            Group(label: "Earlier", rows: earlier),
        ].filter { !$0.rows.isEmpty }
    }

    var isEmpty: Bool { rows.isEmpty }

    static func title(for agent: AgentSnapshot) -> String {
        let title = agent.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (title?.isEmpty == false ? title : nil) ?? "New agent"
    }
}
#endif
