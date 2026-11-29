#if canImport(UIKit)
import Foundation
import PaseoProtocol

/// One workspace's current review attachment plus the draft scope that owns it. Every composer in
/// the workspace (agent chats and the new-session draft) shows it as the editable "Review" pill,
/// upstream's workspace-scoped review attachment.
struct WorkspaceReviewPill: Equatable, Sendable {
    let key: WorkspaceReviewDraftKey
    let attachment: AgentAttachment.ReviewAttachment
}
#endif
