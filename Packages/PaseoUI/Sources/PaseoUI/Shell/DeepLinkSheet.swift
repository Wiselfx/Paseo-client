#if canImport(UIKit)
import Foundation

/// One sheet a `paseo://` link asked for. Context rides along so the sheet opens scoped:
/// New workspace's project and name, the workspace whose setup was linked.
enum DeepLinkSheet: Identifiable {
    case schedules
    case sessions
    /// `hostSection`: a legacy `/h/<id>/settings` link lands on the host's settings page, as
    /// upstream's compat redirect does, not on the roots.
    case settings(hostSection: Bool)
    case newWorkspace(projectID: String?, name: String?)
    case setup(workspaceId: String)

    var id: String {
        switch self {
        case .schedules: "schedules"
        case .sessions: "sessions"
        case .settings(let hostSection): "settings.\(hostSection)"
        case .newWorkspace(let projectID, let name): "new.\(projectID ?? "").\(name ?? "")"
        case .setup(let workspaceId): "setup.\(workspaceId)"
        }
    }
}
#endif
