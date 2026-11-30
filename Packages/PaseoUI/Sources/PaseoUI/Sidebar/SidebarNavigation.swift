#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The rows above the directory: the header items the user kept visible, in their configured
/// order, then Import session and Add project, which are fixed. Settings → Sidebar owns the
/// order and the visibility (`SidebarNavItem`).
struct SidebarNavigation: View {
    let session: HostSession
    let onOpen: (PaseoSidebarSheet) -> Void

    @AppStorage(SidebarNavKeys.headerOrder) private var headerOrder = SidebarNavKeys.defaultHeaderOrder
    @AppStorage(SidebarNavKeys.showNewWorkspace) private var showNewWorkspace = true
    @AppStorage(SidebarNavKeys.showHistory) private var showHistory = true
    @AppStorage(SidebarNavKeys.showSearch) private var showSearch = true
    @AppStorage(SidebarNavKeys.showSchedules) private var showSchedules = true

    var body: some View {
        VStack(spacing: 0) {
            ForEach(visibleItems) { item in
                row(for: item)
            }
            if session.agentControl.isSupported {
                ListRow(title: "Import session", systemImage: "square.and.arrow.down") {
                    onOpen(.importSession)
                }
            }
            if session.workspaceDirectory.supportsProjectAdd {
                ListRow(title: "Add project", systemImage: "folder.badge.plus") { onOpen(.addProject) }
            }
        }
        .padding(.top, 4)
    }

    /// A row shows when its switch is on. New workspace stays visible on every host: upstream
    /// always renders it (`sidebar-nav-rows.tsx`'s `SidebarNewWorkspaceRow` is unconditional)
    /// and uses `workspaceMultiplicity` only to prefill the active workspace's context. The
    /// sheet itself falls back to a project-directory workspace when the host cannot create a
    /// worktree, so hiding the row would leave the Settings → Sidebar switch dead.
    private var visibleItems: [SidebarNavItem] {
        SidebarNavItem.items(in: .header, rawOrder: headerOrder).filter { isVisible($0) }
    }

    private func isVisible(_ item: SidebarNavItem) -> Bool {
        switch item {
        case .newWorkspace: showNewWorkspace
        case .history: showHistory
        case .search: showSearch
        case .schedules: showSchedules
        case .usage: false
        }
    }

    @ViewBuilder
    private func row(for item: SidebarNavItem) -> some View {
        switch item {
        case .newWorkspace:
            ListRow(title: "New workspace", systemImage: "plus") {
                onOpen(.newWorkspace(projectId: nil))
            }
        case .history:
            ListRow(title: "History", systemImage: "clock.arrow.2.circlepath") { onOpen(.history) }
        case .search:
            ListRow(title: "Search", systemImage: "magnifyingglass") { onOpen(.search) }
        case .schedules:
            ListRow(title: "Schedules", systemImage: "clock") { onOpen(.schedules) }
        case .usage:
            // Usage is a footer row in `PaseoSidebar`, never part of this header group.
            EmptyView()
        }
    }
}
#endif
