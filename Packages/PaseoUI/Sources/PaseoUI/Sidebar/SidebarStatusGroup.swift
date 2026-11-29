#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One non-empty status bucket in the "Status" sidebar grouping.
struct SidebarStatusGroup: Identifiable {
    let bucket: SidebarStatusBucket
    let workspaces: [WorkspaceDescriptor]

    var id: String { bucket.id }
}
#endif
