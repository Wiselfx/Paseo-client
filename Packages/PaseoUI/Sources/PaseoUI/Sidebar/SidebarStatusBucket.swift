#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One bucket of the "Status" sidebar grouping, in upstream `STATUS_BUCKET_ORDER`: anything the
/// user has to act on comes before anything still moving on its own, and a quiet workspace last.
enum SidebarStatusBucket: String, CaseIterable, Identifiable, Hashable {
    case needsInput, failed, readyToReview, working, done

    var id: String { rawValue }

    /// Upstream `sidebar.statusBucket.*`.
    var title: String {
        switch self {
        case .needsInput: "Needs input"
        case .failed: "Failed"
        case .readyToReview: "Ready to review"
        case .working: "Working"
        case .done: "Done"
        }
    }

    /// The row dot this bucket's workspaces carry. Resolved through `StatusDot.State` so a group
    /// header and the rows under it cannot disagree about what a bucket looks like.
    var dotState: StatusDot.State {
        switch self {
        case .needsInput: .attention
        case .failed: .failed
        case .readyToReview: .unread
        case .working: .running
        case .done: .idle
        }
    }

    /// The lucide glyphs upstream draws in the header: CircleAlert, CircleX, CircleCheck,
    /// CircleDot, then the muted CircleCheck for a quiet workspace.
    var symbol: String {
        switch self {
        case .needsInput: "exclamationmark.circle"
        case .failed: "xmark.circle"
        case .readyToReview: "checkmark.circle"
        case .working: "smallcircle.filled.circle"
        case .done: "checkmark.circle"
        }
    }

    /// The same ink the row's `StatusDot` uses, selected through `dotState` so the header and
    /// the rows under it cannot disagree about what a bucket looks like.
    var tint: Color {
        switch dotState {
        case .attention: Palette.orange
        case .failed: Palette.failureInk
        case .unread: Palette.unread
        case .running: Palette.ink
        case .idle: Palette.captionInk
        }
    }

    /// Maps the row's aggregate status onto the grouping bucket. The two are the same signal:
    /// a permission read needs input, a finished-but-unseen read ready to review, and a quiet
    /// workspace reads done.
    init(dotState: StatusDot.State) {
        switch dotState {
        case .attention: self = .needsInput
        case .failed: self = .failed
        case .unread: self = .readyToReview
        case .running: self = .working
        case .idle: self = .done
        }
    }

    /// Whether an agent carries the signal this bucket names, using the same precedence the
    /// row's dot uses (`workspaceStatusKind`). The bucket chosen for a workspace decides which
    /// agents' timestamps can date it.
    func carries(_ agent: AgentSnapshot) -> Bool {
        switch self {
        case .needsInput: !agent.pendingPermissions.isEmpty || agent.attentionReason == "permission"
        case .failed: agent.attention == .error || agent.status == .error
        case .readyToReview: agent.attention == .finished
        case .working: agent.status == .running
        case .done: false
        }
    }
}
#endif
