import Foundation

/// Picks the New Agent drafts a launch must abandon because no screen references them.
/// Pure, so the rule is testable without a store or a file (upstream dc66f296da's
/// `discardOrphanedWorkspaceDrafts`).
public enum DraftSweep {
    /// The draft record keys to abandon: active New Agent drafts whose draft id is not in
    /// `referencedDraftIds`. Finalised records (sent or already abandoned) and agent-keyed
    /// drafts are never touched. Sorted so a caller gets a stable order.
    public static func orphanedKeys(
        records: [String: DraftRecord], referencedDraftIds: Set<String>
    ) -> [String] {
        records.compactMap { key, record in
            guard record.lifecycle == .active, let draftId = DraftKey.draftId(of: key) else {
                return nil
            }
            return referencedDraftIds.contains(draftId) ? nil : key
        }
        .sorted()
    }
}
