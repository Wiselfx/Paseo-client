#if canImport(UIKit)
import Foundation
import Observation
import PaseoProtocol

/// The review pill the workspace's Changes page publishes for its composers. Upstream keeps the
/// workspace's review attachment in one workspace-scoped store
/// (`workspace-attachments-store`) that every composer in the scope reads; this is that scope.
/// Agent composers also mirror it per agent (`ComposerAttachmentStore`); the draft composer has no
/// agent id yet, so it reads this store directly.
@MainActor @Observable
final class WorkspaceReviewPillStore {
    static let shared = WorkspaceReviewPillStore()

    private var pills: [String: WorkspaceReviewPill] = [:]

    private init() {}

    /// The workspace's current review pill, or nil while it has none.
    func pill(forWorkspace workspaceId: String) -> WorkspaceReviewPill? {
        pills[workspaceId]
    }

    /// Publishes (or with nil, retires) the workspace's pill. The diff's publisher replaces it.
    func set(_ pill: WorkspaceReviewPill?, forWorkspace workspaceId: String) {
        guard pills[workspaceId] != pill else { return }
        pills[workspaceId] = pill
    }

    /// A sent review leaves the workspace: its pill goes from every composer.
    func clear(keys: Set<WorkspaceReviewDraftKey>) {
        guard !keys.isEmpty else { return }
        for workspaceId in Array(pills.keys) {
            if let pill = pills[workspaceId], keys.contains(pill.key) {
                pills[workspaceId] = nil
            }
        }
    }
}
#endif
