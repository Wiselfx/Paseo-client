#if canImport(UIKit)
/// A navigation the user asked for while a New Agent draft with content was on screen. It runs
/// after the discard confirmation; Keep editing throws it away (upstream dc66f296da).
enum PendingDraftLeave: Equatable {
    case selectAgent(String, closeDrawer: Bool)
    case newSession(workspaceId: String?, userInitiated: Bool, draftId: String?)
}
#endif
