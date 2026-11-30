#if canImport(UIKit)
import PaseoStore

/// One row of the flattened Status grouping: a bucket header, or a workspace under an expanded
/// bucket. Flattening keeps every row a direct child of the sidebar's outer `LazyVStack`, so a
/// large bucket (Done holds every quiet workspace) mounts only the rows on screen instead of
/// building the whole bucket the moment its header is realized.
enum SidebarStatusListRow: Identifiable {
    case header(SidebarStatusGroup)
    case workspace(WorkspaceDescriptor)

    var id: String {
        switch self {
        case .header(let group): "header:\(group.id)"
        case .workspace(let workspace): "workspace:\(workspace.id)"
        }
    }
}
#endif
