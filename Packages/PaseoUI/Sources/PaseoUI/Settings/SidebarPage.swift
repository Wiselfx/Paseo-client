#if canImport(UIKit)
import SwiftUI

/// Settings → Sidebar: the header and footer rows in their display order, each with move
/// controls and a visibility switch. The keys are `@AppStorage`, shared with
/// `Sidebar/SidebarNavigation.swift`, so the sidebar re-reads them live. These rows only hide
/// sidebar rows: Search always lists History, Schedules and Usage (PLAN §RI 9).
struct SidebarPage: View {
    @AppStorage(SidebarNavKeys.showNewWorkspace) private var showNewWorkspace = true
    @AppStorage(SidebarNavKeys.showHistory) private var showHistory = true
    @AppStorage(SidebarNavKeys.showSearch) private var showSearch = true
    @AppStorage(SidebarNavKeys.showSchedules) private var showSchedules = true
    /// Hidden by default; the sidebar's footer says why when the host can't report usage.
    @AppStorage(SidebarNavKeys.showUsage) private var showUsage = false
    @AppStorage(SidebarNavKeys.headerOrder) private var headerOrder = SidebarNavKeys.defaultHeaderOrder
    @AppStorage(SidebarNavKeys.footerOrder) private var footerOrder = SidebarNavKeys.defaultFooterOrder

    var body: some View {
        PageList {
            section(.header)
            section(.footer)
        }
        .inlinePageTitle("Sidebar")
    }

    @ViewBuilder
    private func section(_ section: SidebarNavSection) -> some View {
        let items = SidebarNavItem.items(in: section, rawOrder: rawOrder(for: section))
        Section {
            ForEach(items) { item in
                SidebarNavSettingsRow(
                    item: item,
                    isFirst: item == items.first,
                    isLast: item == items.last,
                    isVisible: visibility(for: item)
                ) { offset in
                    move(item, by: offset, in: section)
                }
                .panelRow()
            }
        } header: {
            PageSectionHeader(section.title)
        } footer: {
            Text(section.detail)
        }
    }

    /// Each switch binds the row's own key, so the sidebar's copy of the setting follows.
    private func visibility(for item: SidebarNavItem) -> Binding<Bool> {
        switch item {
        case .newWorkspace: $showNewWorkspace
        case .history: $showHistory
        case .search: $showSearch
        case .schedules: $showSchedules
        case .usage: $showUsage
        }
    }

    private func rawOrder(for section: SidebarNavSection) -> String {
        switch section {
        case .header: headerOrder
        case .footer: footerOrder
        }
    }

    private func move(_ item: SidebarNavItem, by offset: Int, in section: SidebarNavSection) {
        let next = SidebarNavItem.moved(item, by: offset, in: section, rawOrder: rawOrder(for: section))
        switch section {
        case .header: headerOrder = next
        case .footer: footerOrder = next
        }
    }
}

extension SidebarNavSection {
    fileprivate var title: String {
        switch self {
        case .header: "Header"
        case .footer: "Footer"
        }
    }

    fileprivate var detail: String {
        switch self {
        case .header:
            "Choose which items appear at the top of the sidebar and in what order. Applies immediately."
        case .footer:
            "Choose which rows appear at the bottom of the sidebar and in what order. Applies immediately. Usage draws the windows pinned in Settings → Host → Usage."
        }
    }
}
#endif
