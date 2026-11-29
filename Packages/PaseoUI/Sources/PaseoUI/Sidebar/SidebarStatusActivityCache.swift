#if canImport(UIKit)
import Foundation

/// Remembers when each workspace entered its status bucket, so a running workspace keeps its
/// place while the agent's `updatedAt` advances mid-turn. Mirrors upstream
/// `buildWorkspaceAgentActivityIndex`: the entry time is reused while the same agent stays in the
/// same bucket, and only a real status or determining-agent change re-stamps it.
@MainActor
final class SidebarStatusActivityCache {
    struct Entry: Equatable {
        let agentId: String?
        let bucket: SidebarStatusBucket
        let date: Date
    }

    private var entries: [String: Entry] = [:]

    /// The date `workspace` entered `bucket`, given this pass's determining agent and raw stamp.
    /// A nil `rawDate` (the workspace itself dates the bucket) clears the entry, so a later
    /// re-entry starts a fresh clock.
    func enteredDate(
        workspaceId: String, bucket: SidebarStatusBucket, agentId: String?, rawDate: Date?
    ) -> Date? {
        guard let rawDate else {
            entries[workspaceId] = nil
            return nil
        }
        if let entry = entries[workspaceId], entry.agentId == agentId, entry.bucket == bucket {
            return entry.date
        }
        entries[workspaceId] = Entry(agentId: agentId, bucket: bucket, date: rawDate)
        return rawDate
    }
}
#endif
