#if canImport(UIKit)
import Foundation
import PaseoProtocol

/// The subagent archive rules, from upstream `subagents/archive-finished.ts` and
/// `subagents/archive-subagent.ts`: which rows a bulk archive may touch, and the confirmation
/// that names one child.
///
/// Bulk archiving has two halves. Provider subagents are read-only client rows, so "archiving"
/// one only hides it locally for this session (`dismissProviderSubagents` upstream). Managed
/// children are ordinary agents, so they are archived on the daemon one at a time; a child that
/// resumed, lost its parent, or gained background work while the earlier archives ran is skipped,
/// and a failed archive is retried against the authoritative snapshot rather than the row.
enum SubagentArchive {
    /// The bulk archive's visible state, upstream `ArchiveFinishedStatus` plus its counts. The
    /// failed case carries the retryable failures only, so "Retry (n/n)" never promises more
    /// than the next press can archive.
    enum FinishedState: Equatable {
        case idle
        case archiving(completed: Int, total: Int)
        case failed(failed: Int, total: Int)

        var isArchiving: Bool {
            if case .archiving = self { return true }
            return false
        }
    }

    /// A provider row is finished once its provider stopped working. Running and unknown
    /// statuses stay: upstream lists `completed | failed | canceled` only.
    static func isFinished(provider item: ProviderSubagent) -> Bool {
        return switch item.status {
        case .completed, .failed, .canceled: true
        case .running, .unknown: false
        }
    }

    /// Upstream `canArchiveManagedSubagent`: a managed child of this parent that is not archived,
    /// has no background work, and is idle or errored. A resumed (`running`) or initializing
    /// child is never touched.
    static func canArchive(_ agent: AgentSnapshot) -> Bool {
        agent.archivedAt == nil
            && (agent.backgroundWork?.count ?? 0) == 0
            && (agent.status == .idle || agent.status == .error)
    }

    /// Upstream `isAgentRunning` as the archive dialog reads it: a foreground turn, or any
    /// background work still running.
    static func isRunning(_ agent: AgentSnapshot) -> Bool {
        agent.status == .running || (agent.backgroundWork?.running ?? 0) > 0
    }

    /// Upstream `resolveSubagentLabel`: a blank title, or the "new agent" placeholder, names
    /// nothing and must not be read back to the person.
    static func resolvedLabel(_ agent: AgentSnapshot) -> String? {
        let trimmed = agent.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty, trimmed.lowercased() != "new agent" else { return nil }
        return trimmed
    }

    static func dialogTitle(_ agent: AgentSnapshot) -> String {
        isRunning(agent) ? "Archive running subagent?" : "Archive subagent?"
    }

    /// Three messages, in upstream's order: running work, otherwise passive background work
    /// (which archiving stops), otherwise a plain removal from the track.
    static func dialogMessage(_ agent: AgentSnapshot) -> String {
        let label = resolvedLabel(agent) ?? "this subagent"
        if isRunning(agent) {
            return "\(label) is still running. Archiving it will stop the subagent and remove it from the track."
        }
        if (agent.backgroundWork?.count ?? 0) > 0 {
            return "Archiving \(label) will stop its background work and remove it from the track."
        }
        return "Remove \(label) from the track. The subagent will be archived."
    }

    /// Identity of the rows a bulk archive would touch. Upstream keeps a failed retry visible
    /// until this set changes (`archive-finished.ts:setRows`): status changes and reordering keep
    /// it, membership changes clear it.
    static func signature(providerIDs: [String], managedIDs: [String]) -> String {
        (providerIDs + managedIDs).sorted().joined(separator: "\u{0}")
    }
}
#endif
