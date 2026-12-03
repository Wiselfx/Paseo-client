#if canImport(UIKit)
import Foundation
import PaseoStore

/// A workspace link held until the directory has hydrated, so "missing" means archived rather
/// than not loaded yet.
struct PendingWorkspaceLink: Equatable {
    var workspaceId: String
    var open: WorkspaceOpenIntent?
}
#endif
