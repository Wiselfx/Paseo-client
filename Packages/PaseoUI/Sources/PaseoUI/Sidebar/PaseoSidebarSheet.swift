#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

enum PaseoSidebarSheet: Identifiable {
    case settings
    case schedules
    case history
    case search
    /// `projectId` preselects a project; nil leaves the sheet's own default (the selected
    /// workspace's project) in charge.
    case newWorkspace(projectId: String?)
    case addProject
    case importSession
    case usage
    case newLabel(WorkspaceDescriptor)
    case labelsManager
    case project(WorkspaceProjectDescriptor)

    var id: String {
        switch self {
        case .settings: "settings"
        case .schedules: "schedules"
        case .history: "history"
        case .search: "search"
        // The project rides the identity so a second project's "+" builds a fresh sheet with
        // its own default instead of reusing the previous selection.
        case .newWorkspace(let projectId): "newWorkspace:\(projectId ?? "")"
        case .addProject: "addProject"
        case .importSession: "importSession"
        case .usage: "usage"
        case .newLabel(let target): "newLabel:\(target.id)"
        case .labelsManager: "labelsManager"
        case .project(let target): "project:\(target.projectId)"
        }
    }
}
#endif
