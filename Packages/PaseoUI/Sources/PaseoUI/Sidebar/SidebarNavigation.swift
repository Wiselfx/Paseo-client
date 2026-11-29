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

    /// A row shows when its switch is on and the host supports it: New workspace is absent on a
    /// host that cannot create one, whatever the setting says.
    private var visibleItems: [SidebarNavItem] {
        SidebarNavItem.items(in: .header, rawOrder: headerOrder).filter { item in
            isVisible(item) && isSupported(item)
        }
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

    private func isSupported(_ item: SidebarNavItem) -> Bool {
        switch item {
        case .newWorkspace: session.workspaceDirectory.supportsWorkspaceCreate
        case .history, .search, .schedules, .usage: true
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
