#if canImport(UIKit)
import SwiftUI

/// Sidebar grouping: project buckets (default), status buckets, or date buckets by last
/// activity. Persisted per device.
enum SidebarGrouping: String, CaseIterable, Identifiable {
    case project, status, date

    var id: String { rawValue }
    var title: String {
        switch self {
        case .project: "Project"
        case .status: "Status"
        case .date: "Date"
        }
    }
}
#endif
