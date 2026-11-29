#if canImport(UIKit)
import Foundation

/// Where a sidebar row's title comes from: the workspace's own title, or its branch.
///
/// Upstream `WorkspaceTitleSource` (`packages/app/src/hooks/use-settings/storage.ts`). The
/// default is the title; "branch" falls back to the workspace name when the checkout has no
/// branch. Persisted per device with the other sidebar preferences.
enum SidebarTitleSource: String, CaseIterable, Identifiable {
    case title, branch

    var id: String { rawValue }

    var label: String {
        switch self {
        case .title: "Title"
        case .branch: "Branch name"
        }
    }
}
#endif
