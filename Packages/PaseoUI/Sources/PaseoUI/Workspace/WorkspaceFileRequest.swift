#if canImport(UIKit)
/// One "Add to chat" request. The id keeps two requests for the same path distinct, so the
/// composer's `onChange` fires on the second press even though the path did not change.
struct WorkspaceFileRequest: Equatable, Identifiable {
    let id: Int
    let path: String
}
#endif
