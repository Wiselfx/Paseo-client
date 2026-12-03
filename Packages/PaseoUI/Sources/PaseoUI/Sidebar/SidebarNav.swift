#if canImport(UIKit)
import Foundation

/// The sidebar's reorderable rows and their stored order (ST46).
///
/// Upstream keeps the same built-ins in `packages/app/src/sidebar-nav/model.ts`: the header is
/// New workspace, History, Search and Schedules; the footer holds Usage. The visibility toggles
/// stay separate per-row `@AppStorage` keys (the ones the sidebar already used), and the order is
/// one comma-joined string per section. A stored order only wins for the items it names: missing
/// rows are appended in the default order and unknown or duplicate keys are dropped, which is
/// upstream's `resolveSidebarNavItems`.
enum SidebarNavSection: String {
    case header
    case footer
}

enum SidebarNavItem: String, CaseIterable, Identifiable {
    case newWorkspace
    case history
    case search
    case schedules
    case usage

    var id: String { rawValue }

    var section: SidebarNavSection {
        switch self {
        case .newWorkspace, .history, .search, .schedules: .header
        case .usage: .footer
        }
    }

    var title: String {
        switch self {
        case .newWorkspace: "New workspace"
        case .history: "History"
        case .search: "Search"
        case .schedules: "Schedules"
        case .usage: "Usage"
        }
    }

    /// Matches the glyph the sidebar's row uses.
    var systemImage: String {
        switch self {
        case .newWorkspace: "plus"
        case .history: "clock.arrow.2.circlepath"
        case .search: "magnifyingglass"
        case .schedules: "clock"
        case .usage: "chart.bar"
        }
    }

    /// Settings → Sidebar's switch. The identifiers the page already used are kept.
    var toggleIdentifier: String {
        switch self {
        case .newWorkspace: "settings.sidebar.showNewWorkspace"
        case .history: "settings.sidebar.showHistory"
        case .search: "settings.sidebar.showSearch"
        case .schedules: "settings.sidebar.showSchedules"
        case .usage: "settings.sidebar.showUsage"
        }
    }

    /// Every item of a section in stored order, then the ones the stored order did not name.
    static func items(in section: SidebarNavSection, rawOrder: String) -> [SidebarNavItem] {
        var items: [SidebarNavItem] = []
        for key in rawOrder.split(separator: ",") {
            let name = String(key).trimmingCharacters(in: .whitespaces)
            guard let item = SidebarNavItem(rawValue: name), item.section == section,
                  !items.contains(item)
            else { continue }
            items.append(item)
        }
        // A newly added row appears at the end rather than vanishing for everyone with a saved
        // order (upstream appends items the preference does not know yet).
        for item in allCases where item.section == section && !items.contains(item) {
            items.append(item)
        }
        return items
    }

    /// The stored order after moving one row by `offset` places. At a boundary, and for a key the
    /// section does not own, the resolved order is written back unchanged.
    static func moved(
        _ item: SidebarNavItem,
        by offset: Int,
        in section: SidebarNavSection,
        rawOrder: String
    ) -> String {
        var order = items(in: section, rawOrder: rawOrder)
        if let from = order.firstIndex(of: item) {
            let to = from + offset
            if order.indices.contains(to) {
                order.swapAt(from, to)
            }
        }
        return order.map(\.rawValue).joined(separator: ",")
    }
}

/// `@AppStorage` keys shared by the sidebar and Settings → Sidebar.
enum SidebarNavKeys {
    static let headerOrder = "paseo.sidebar.headerOrder"
    static let footerOrder = "paseo.sidebar.footerOrder"
    /// Shared by the sidebar and Search's Group row, so the key lives in one place.
    static let groupBy = "paseo.sidebar.groupBy"
    static let showNewWorkspace = "paseo.sidebar.showNewWorkspace"
    static let showHistory = "paseo.sidebar.showHistory"
    static let showSearch = "paseo.sidebar.showSearch"
    static let showSchedules = "paseo.sidebar.showSchedules"
    /// Usage stays opt-in here, unlike upstream's summary default (our toolbar block needs a
    /// host that reports usage).
    static let showUsage = "paseo.usage.showInSidebar"

    static let defaultHeaderOrder = "newWorkspace,history,search,schedules"
    static let defaultFooterOrder = "usage"
}
#endif
