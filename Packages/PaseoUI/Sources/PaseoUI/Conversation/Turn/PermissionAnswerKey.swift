import Foundation

/// Which answer a permission card is waiting on. The daemon's actions carry stable ids but
/// free-text labels, so a title is not an identity: two allow variants (or a custom dismiss
/// label that reads "Submit") must not both light up as pending.
enum PermissionAnswerKey: Equatable {
    /// One of the daemon's actions, by its id (`AgentPermissionAction.id`).
    case action(String)
    /// The question card's Submit button.
    case submit
    /// The question card's dismiss button, whatever its label.
    case dismiss
}
