#if canImport(UIKit)
import Foundation
import PaseoProtocol

/// The content identity a removed review pill suppresses, matching upstream's `getAttachmentKey`:
/// the diff plus each comment's anchor and body, deliberately **excluding** the surrounding diff
/// `context`. A reload that only changes context keeps the removal, while an edited comment
/// changes the identity and brings the pill back (upstream filters its suppressed keys to the
/// current attachment).
struct WorkspaceReviewContent: Equatable, Sendable {
    struct Comment: Equatable, Sendable {
        let filePath: String
        let side: AgentAttachment.ReviewAttachment.Comment.Side
        let lineNumber: Int
        let body: String
    }

    let cwd: String
    let mode: AgentAttachment.ReviewAttachment.Mode
    let baseRef: String?
    let comments: [Comment]

    init(_ attachment: AgentAttachment.ReviewAttachment) {
        cwd = attachment.cwd
        mode = attachment.mode
        baseRef = attachment.baseRef
        comments = attachment.comments.map {
            Comment(filePath: $0.filePath, side: $0.side, lineNumber: $0.lineNumber, body: $0.body)
        }
    }
}
#endif
