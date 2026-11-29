#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

extension PaseoSidebar {
    func projectRow(_ group: WorkspaceGroup) -> some View {
        let directory = session.workspaceDirectory
        return SidebarProjectHeader(
            title: projectTitle(group.project),
            collapsed: isCollapsed(group.id),
            supportsRemove: directory.supportsProjectRemove,
            // A git checkout can always branch off; a non-git directory needs the host's
            // workspaceMultiplicity to gain an independent workspace (upstream's
            // `resolveNewWorkspaceTarget` gate).
            showsNewWorkspace: group.project.projectKind == .git
                || directory.supportsWorkspaceCreate
        ) { action in
            handleProjectAction(action, group: group)
        }
    }

    func handleProjectAction(_ action: SidebarProjectHeaderAction, group: WorkspaceGroup) {
        switch action {
        case .toggleCollapsed:
            toggleCollapsed(group.id)
        case .newWorkspace:
            // The header's "+" preselects this project in the New workspace sheet, the same
            // destination the global row opens with no project chosen.
            sheet = .newWorkspace(projectId: group.project.projectId)
        case .rename:
            renameText = group.project.projectCustomName ?? ""
            renamingProject = group.project
        case .openSettings:
            sheet = .project(group.project)
        case .copyPath:
            Clipboard.copy(group.project.projectRootPath)
            showToast("Path copied")
        case .remove:
            projectPendingRemoval = group.project
        }
    }

    func projectTitle(_ project: WorkspaceProjectDescriptor) -> String {
        project.projectCustomName ?? project.projectDisplayName
    }

    // MARK: Collapse state

    func isCollapsed(_ projectId: String) -> Bool {
        preferences.isCollapsed(projectId: projectId)
    }

    func toggleCollapsed(_ projectId: String) {
        preferences.toggleCollapsed(projectId: projectId)
    }
}
#endif
